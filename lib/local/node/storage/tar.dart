import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'byte_reader.dart';

/// A file on its way into an archive.
final class TarSource {
  /// The file at [path], called [name] in the archive.
  const TarSource.file(this.name, String this.path) : bytes = null;

  const TarSource.bytes(this.name, Uint8List this.bytes) : path = null;

  final String name;
  final String? path;
  final Uint8List? bytes;
}

const int _block = 512;

/// Writes an archive in the format of POSIX, which every computer can open.
///
/// A file that is gone meanwhile is left out. One that gets shorter while it is
/// read is filled up with zeros, as `tar` does. [onBytes] tells how much of the
/// files was read.
Stream<List<int>> writeTar(
  Iterable<TarSource> sources, {
  void Function(int bytes)? onBytes,
}) async* {
  for (final source in sources) {
    if (source.bytes case final bytes?) {
      yield _headerOf(source.name, bytes.length);
      yield bytes;
      yield _paddingAfter(bytes.length);
      onBytes?.call(bytes.length);
      continue;
    }
    final RandomAccessFile file;
    try {
      file = await File(source.path!).open();
    } on PathNotFoundException {
      continue;
    }
    try {
      final length = await file.length();
      yield _headerOf(source.name, length);
      var left = length;
      while (left > 0) {
        final read = await file.read(min(left, 1 << 16));
        final chunk = read.isEmpty ? Uint8List(min(left, 1 << 16)) : read;
        yield chunk;
        left -= chunk.length;
        onBytes?.call(chunk.length);
      }
      yield _paddingAfter(length);
    } finally {
      await file.close();
    }
  }
  yield Uint8List(2 * _block);
}

Uint8List _paddingAfter(int length) => Uint8List(-length % _block);

/// The header of one file, with an extended one before it when the plain one
/// cannot hold the name or the size.
Uint8List _headerOf(String name, int length) {
  final raw = utf8.encode(name);
  if (raw.length <= 100 && raw.length == name.length && length < 1 << 33) {
    return _plainHeader(raw, length, type: 0x30);
  }
  final facts = BytesBuilder()
    ..add(_record('path', name))
    ..add(_record('size', '$length'));
  final body = facts.takeBytes();
  return (BytesBuilder()
        ..add(_plainHeader(utf8.encode('PaxHeaders'), body.length, type: 0x78))
        ..add(body)
        ..add(_paddingAfter(body.length))
        ..add(
          _plainHeader(utf8.encode('file'), min(length, _maxSize), type: 0x30),
        ))
      .takeBytes();
}

const int _maxSize = (1 << 33) - 1;

/// A record says how long it is, itself included.
Uint8List _record(String key, String value) {
  final rest = utf8.encode(' $key=$value\n');
  var length = rest.length + 1;
  while ('$length'.length + rest.length != length) {
    length = '$length'.length + rest.length;
  }
  return Uint8List.fromList([...ascii.encode('$length'), ...rest]);
}

Uint8List _plainHeader(List<int> name, int length, {required int type}) {
  final header = Uint8List(_block);
  void put(int at, List<int> bytes) =>
      header.setRange(at, at + bytes.length, bytes);
  void number(int at, int width, int value) =>
      put(at, ascii.encode(value.toRadixString(8).padLeft(width - 1, '0')));
  put(0, name);
  // Only the owner may read what is unpacked.
  number(100, 8, 384);
  number(108, 8, 0);
  number(116, 8, 0);
  number(124, 12, length);
  number(136, 12, 0);
  put(148, ascii.encode('        '));
  header[156] = type;
  put(257, ascii.encode('ustar\u000000'));
  final sum = header.fold(0, (sum, byte) => sum + byte);
  put(148, ascii.encode('${sum.toRadixString(8).padLeft(6, '0')}\u0000 '));
  return header;
}

/// A file found in an archive. Its content is [length] bytes long and must be
/// taken with [chunks] before the next entry is asked for.
final class TarEntry {
  const TarEntry(this.name, this.length, this.chunks);

  final String name;
  final int length;
  final Stream<Uint8List> chunks;
}

/// The files of an archive. Folders, links and everything else are left out.
///
/// Throws a [FormatException] when it is damaged or does not have its end.
Stream<TarEntry> readTar(ByteReader input) async* {
  String? longName;
  int? longSize;
  while (true) {
    final header = await input.take(_block);
    if (header.every((byte) => byte == 0)) return;
    _checkSum(header);
    final length = longSize ?? _number(header, 124, 12);
    if (length < 0) throw const FormatException('A size is negative');
    final type = header[156];
    if (type == 0x78) {
      if (length > 1 << 20) throw const FormatException('A header is too long');
      final facts = _facts(await input.take(length));
      longName = facts['path'];
      longSize = switch (facts['size']) {
        null => null,
        final size => int.parse(size),
      };
      await input.skip(-length % _block);
      continue;
    }
    if (type == 0x30 || type == 0) {
      var isTaken = false;
      yield TarEntry(longName ?? _name(header), length, () {
        isTaken = true;
        return input.takeChunks(length);
      }());
      assert(isTaken, 'The content comes with the entry');
    } else {
      await input.skip(length);
    }
    await input.skip(-length % _block);
    longName = null;
    longSize = null;
  }
}

void _checkSum(Uint8List header) {
  var sum = 0;
  for (var i = 0; i < _block; i++) {
    sum += i >= 148 && i < 156 ? 0x20 : header[i];
  }
  if (sum != _number(header, 148, 8)) {
    throw const FormatException('A header is damaged');
  }
}

int _number(Uint8List header, int at, int width) {
  final text = ascii
      .decode(header.sublist(at, at + width), allowInvalid: true)
      .replaceAll(RegExp('[\u0000 ]+'), '');
  return text.isEmpty ? 0 : int.parse(text, radix: 8);
}

String _text(Uint8List header, int at, int width) {
  final field = header.sublist(at, at + width);
  final end = field.indexOf(0);
  return utf8.decode(end < 0 ? field : field.sublist(0, end));
}

String _name(Uint8List header) {
  final name = _text(header, 0, 100);
  final hasPrefix = _text(header, 257, 5) == 'ustar';
  final prefix = hasPrefix ? _text(header, 345, 155) : '';
  return prefix.isEmpty ? name : '$prefix/$name';
}

Map<String, String> _facts(Uint8List body) {
  final facts = <String, String>{};
  var at = 0;
  while (at < body.length) {
    final space = body.indexOf(0x20, at);
    if (space < 0) break;
    final length = int.parse(ascii.decode(body.sublist(at, space)));
    if (length <= space - at + 1 || at + length > body.length) {
      throw const FormatException('A header is damaged');
    }
    final record = body.sublist(space + 1, at + length - 1);
    final equals = record.indexOf(0x3d);
    if (equals > 0) {
      final key = utf8.decode(record.sublist(0, equals));
      // Others can hold any bytes, such as the attributes that macOS adds.
      if (key == 'path' || key == 'size') {
        facts[key] = utf8.decode(record.sublist(equals + 1));
      }
    }
    at += length;
  }
  return facts;
}
