import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/local/node/storage/byte_reader.dart';
import 'package:flutterclaw/local/node/storage/sealing.dart';
import 'package:flutterclaw/local/node/storage/tar.dart';

const KeyCost _cheap = KeyCost(memoryKiB: 64, passes: 1);

Uint8List _noise(int length, [int seed = 1]) {
  final random = Random(seed);
  return Uint8List.fromList([
    for (var i = 0; i < length; i++) random.nextInt(256),
  ]);
}

/// In pieces of all sizes, as files and pipes deliver them.
Stream<List<int>> _pieces(List<int> bytes) async* {
  final random = Random(2);
  for (var at = 0; at < bytes.length;) {
    final end = min(bytes.length, at + random.nextInt(9000));
    yield bytes.sublist(at, end);
    at = end;
  }
}

Future<Uint8List> _join(Stream<List<int>> stream) async {
  final all = BytesBuilder();
  await stream.forEach(all.add);
  return all.takeBytes();
}

Future<Uint8List> _sealed(List<int> plain, {String password = 'pass'}) =>
    _join(seal(_pieces(plain), password: password, cost: _cheap));

Future<Uint8List> _opened(List<int> sealed, {String password = 'pass'}) =>
    _join(unseal(ByteReader(_pieces(sealed)), password: password));

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('archive_'));
  tearDown(() => root.deleteSync(recursive: true));

  group('sealing', () {
    test('gives back what went in, whatever its length', () async {
      const piece = 64 * 1024;
      for (final length in [0, 1, piece - 1, piece, piece + 1, 2 * piece]) {
        final plain = _noise(length);
        expect(await _opened(await _sealed(plain)), plain, reason: '$length');
      }
    });

    test('two files are never the same', () async {
      expect(await _sealed([1, 2, 3]), isNot(await _sealed([1, 2, 3])));
    });

    test('another password does not open it', () async {
      final sealed = await _sealed(_noise(100));
      await expectLater(
        _opened(sealed, password: 'Pass'),
        throwsA(isA<WrongPassword>()),
      );
    });

    test('nothing can be changed, cut off, moved or added', () async {
      const length = 3 * 64 * 1024 + 5;
      const piece = 64 * 1024 + 16;
      const head = 33;
      final sealed = await _sealed(_noise(length));
      Uint8List changedAt(int at) => Uint8List.fromList(sealed)..[at] ^= 1;
      final swapped = Uint8List.fromList([
        ...sealed.sublist(0, head),
        ...sealed.sublist(head + piece, head + 2 * piece),
        ...sealed.sublist(head, head + piece),
        ...sealed.sublist(head + 2 * piece),
      ]);
      final damaged = {
        'the end': changedAt(sealed.length - 1),
        'a piece': changedAt(head + piece + 9),
        'the salt': changedAt(20),
        'cut between pieces': sealed.sublist(0, head + 2 * piece),
        'cut within a piece': sealed.sublist(0, head + 2 * piece + 7),
        'only the head': sealed.sublist(0, head),
        'pieces in another order': swapped,
        'more at the end': Uint8List.fromList([...sealed, 0]),
      };
      for (final MapEntry(key: what, value: bytes) in damaged.entries) {
        await expectLater(
          _opened(bytes),
          throwsA(anyOf(isA<FormatException>(), isA<WrongPassword>())),
          reason: what,
        );
      }
    });

    test('a file cannot ask for all the memory of the phone', () async {
      final sealed = await _sealed([1]);
      ByteData.sublistView(sealed).setUint32(9, 1 << 30);
      await expectLater(_opened(sealed), throwsFormatException);
    });
  });

  group('archives', () {
    final long = '${List.filled(40, 'folder').join('/')}/añejo 🦞.txt';

    Future<Uint8List> archive({void Function(int bytes)? onBytes}) {
      File('${root.path}/a').writeAsBytesSync(_noise(70000));
      File('${root.path}/empty').writeAsBytesSync(const []);
      return _join(
        writeTar([
          TarSource.bytes('about.json', utf8.encode('{}')),
          TarSource.file('home/a', '${root.path}/a'),
          TarSource.file(long, '${root.path}/a'),
          TarSource.file('gone', '${root.path}/gone'),
          TarSource.file('empty', '${root.path}/empty'),
        ], onBytes: onBytes),
      );
    }

    test('are read again', () async {
      var bytes = 0;
      final tar = await archive(onBytes: (more) => bytes += more);
      expect(bytes, 140002);
      final found = <String, int>{};
      await for (final entry in readTar(ByteReader(_pieces(tar)))) {
        found[entry.name] = (await _join(entry.chunks)).length;
      }
      expect(found, {
        'about.json': 2,
        'home/a': 70000,
        long: 70000,
        'empty': 0,
      });
    });

    test('pass over what they say in bytes that are no text', () async {
      final record = [
        ...ascii.encode('22 SCHILY.xattr.a='),
        ...[0xff, 0x80, 0x00],
        0x0a,
      ];
      Uint8List header(String name, int length, String type) {
        final block = Uint8List(512);
        void put(int at, String text) => block.setAll(at, ascii.encode(text));
        put(0, name);
        put(124, length.toRadixString(8).padLeft(11, '0'));
        put(148, ' ' * 8);
        put(156, type);
        final sum = block.fold(0, (sum, byte) => sum + byte);
        put(148, '${sum.toRadixString(8).padLeft(6, '0')}\u0000 ');
        return block;
      }

      final tar = [
        ...header('PaxHeader', record.length, 'x'),
        ...record,
        ...Uint8List(512 - record.length),
        ...header('a', 0, '0'),
        ...Uint8List(1024),
      ];
      final names = [
        await for (final entry in readTar(ByteReader(_pieces(tar)))) entry.name,
      ];
      expect(names, ['a']);
    });

    test('open with the tar of a computer, and the other way round', () async {
      final file = File('${root.path}/x.tar')
        ..writeAsBytesSync(await archive());
      final into = Directory('${root.path}/out')..createSync();
      final result = await Process.run('tar', [
        '-xf',
        file.path,
        '-C',
        into.path,
      ]);
      expect((result.exitCode, result.stderr), (0, ''));
      expect(File('${into.path}/$long').readAsBytesSync(), _noise(70000));

      for (final format in ['ustar', 'pax']) {
        final made = await Process.run('tar', [
          '--format=$format',
          '-cf',
          '${root.path}/y.tar',
          '-C',
          root.path,
          'a',
          'empty',
        ]);
        expect(made.exitCode, 0);
        final names = [
          await for (final entry in readTar(
            ByteReader(File('${root.path}/y.tar').openRead()),
          ))
            '${entry.name} ${(await _join(entry.chunks)).length}',
        ];
        // The tar of macOS puts what it knows of a file beside it, as `._a`.
        expect(names.where((name) => !name.startsWith('._')), [
          'a 70000',
          'empty 0',
        ]);
      }
    });

    test('that are damaged or cut off are refused', () async {
      final tar = await archive();
      Future<void> read(List<int> bytes) async {
        await for (final entry in readTar(ByteReader(_pieces(bytes)))) {
          await entry.chunks.drain<void>();
        }
      }

      await expectLater(
        read(tar.sublist(0, tar.length - 1024)),
        throwsFormatException,
      );
      await expectLater(read(tar.sublist(0, 5000)), throwsFormatException);
      await expectLater(read(tar..[3] ^= 1), throwsFormatException);
      await expectLater(read(_noise(2000)), throwsFormatException);
    });
  });
}
