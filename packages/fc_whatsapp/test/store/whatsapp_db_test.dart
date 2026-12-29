import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_whatsapp/src/crypto/primitives.dart';
import 'package:fc_whatsapp/src/store/link_store.dart';
import 'package:fc_whatsapp/src/store/whatsapp_db.dart';
import 'package:fc_whatsapp/src/wire/address.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  final key = randomBytes(32);
  late Directory folder;
  late String path;

  setUp(() {
    folder = Directory.systemTemp.createTempSync('whatsapp_db');
    path = p.join(folder.path, 'inner', 'whatsapp.db');
  });
  tearDown(() => folder.deleteSync(recursive: true));

  DeviceLink linked() => DeviceLink.generate().copyWith(
    me: WaAddress.parse('34600000001:7@s.whatsapp.net'),
    lid: WaAddress.parse('9988:7@lid'),
    name: 'Ana María',
    account: Uint8List.fromList([1, 2, 3]),
    platform: 'android',
    routingInfo: Uint8List.fromList([4]),
  );

  test('the link survives a restart', () {
    final link = linked();
    WhatsAppDb.open(path, key: key)
      ..link.write(link)
      ..close();
    final db = WhatsAppDb.open(path, key: key);
    addTearDown(db.close);
    final read = db.link.read()!;
    expect(read.isLinked, isTrue);
    expect(read.noise.publicKey, link.noise.publicKey);
    expect(read.identity.privateKey, link.identity.privateKey);
    expect(read.registrationId, link.registrationId);
    expect(read.advSecret, link.advSecret);
    expect(read.me, link.me);
    expect(read.lid, link.lid);
    expect(read.name, 'Ana María');
    expect(read.account, [1, 2, 3]);
    expect(read.platform, 'android');
    expect(read.routingInfo, [4]);
    expect('$read', 'DeviceLink(linked)');
  });

  test('a link that was broken off does not count', () {
    final db = WhatsAppDb.memory();
    expect(db.link.read(), isNull);
    db.link
      ..update((link) => fail('There is none'))
      ..write(DeviceLink.generate())
      ..update((link) => link.copyWith(me: const WaAddress('34600000001')));
    expect(db.link.read()!.isLinked, isFalse);
  });

  test('no secret is in the file as it is', () {
    final link = linked();
    final db = WhatsAppDb.open(path, key: key)..link.write(link);
    db.people.writeGroup(
      WaAddress.parse('1203@g.us'),
      'Friends of the forest',
      DateTime.utc(2027),
    );
    db.close();
    final content = latin1.decode(File(path).readAsBytesSync());
    for (final secret in [
      link.noise.privateKey,
      link.identity.privateKey,
      link.advSecret,
      ascii.encode('Friends of the forest'),
    ]) {
      expect(content.contains(latin1.decode(secret)), isFalse);
    }
  });

  test('a file that another key made is set aside', () {
    WhatsAppDb.open(path, key: key)
      ..link.write(linked())
      ..close();
    final db = WhatsAppDb.open(path, key: randomBytes(32));
    addTearDown(db.close);
    expect(db.link.read(), isNull);
    expect(File('$path.damaged').existsSync(), isTrue);
  });

  test('a damaged file is set aside, and only the last one stays', () {
    for (var i = 0; i < 2; i++) {
      WhatsAppDb.open(path, key: key)
        ..link.write(linked())
        ..close();
      File(path).writeAsStringSync('no database $i ' * 200);
      final db = WhatsAppDb.open(path, key: key);
      expect(db.link.read(), isNull);
      db.close();
    }
    expect(
      File('$path.damaged').readAsStringSync(),
      startsWith('no database 1'),
    );
    expect(File(path).parent.listSync(), hasLength(2));
  });

  test('a file of a newer version is left alone', () {
    final db = WhatsAppDb.open(path, key: key)
      ..link.write(linked())
      ..run('PRAGMA user_version = 99');
    db.close();
    expect(() => WhatsAppDb.open(path, key: key), throwsStateError);
    expect(File('$path.damaged').existsSync(), isFalse);
  });

  test('a sealed value belongs to its place', () {
    final db = WhatsAppDb.memory();
    final sealed = db.seal('sessions', 'a', [1, 2]);
    expect(db.unseal('sessions', 'a', sealed), [1, 2]);
    final failure = throwsA(isA<CryptoFailure>());
    expect(() => db.unseal('sessions', 'b', sealed), failure);
    expect(() => db.unseal('inbox', 'a', sealed), failure);
    expect(() => db.unseal('sessions', 'a', Uint8List(3)), failure);
    expect(db.seal('sessions', 'a', [1, 2]), isNot(sealed));
  });

  test('a transaction inside another belongs to it', () {
    final db = WhatsAppDb.memory();
    db.transaction(() {
      db.facts.writeNumber('outer', 1);
      expect(
        () => db.transaction(() {
          db.facts.writeNumber('inner', 1);
          throw const FormatException();
        }),
        throwsFormatException,
      );
      db.transaction(() => db.facts.writeNumber('other', 1));
    });
    expect(db.facts.readNumber('outer'), 1);
    expect(db.facts.readNumber('inner'), isNull);
    expect(db.facts.readNumber('other'), 1);

    expect(
      () => db.transaction(() {
        db.transaction(() => db.facts.writeNumber('other', 2));
        throw const FormatException();
      }),
      throwsFormatException,
    );
    expect(db.facts.readNumber('other'), 1);
  });

  test('nothing is left of a forgotten link', () {
    final db = WhatsAppDb.open(path, key: key)..link.write(linked());
    db.preKeys.toUpload(2);
    db.sessions.writeIdentity(const WaAddress('34600000002'), Uint8List(32));
    db.forgetEverything();
    expect(db.link.read(), isNull);
    expect(db.preKeys.find(1), isNull);
    expect(db.sessions.identity(const WaAddress('34600000002')), isNull);
    db.close();
    for (final file in File(path).parent.listSync()) {
      final content = latin1.decode((file as File).readAsBytesSync());
      expect(content, isNot(contains('34600000002')));
    }
    WhatsAppDb.open(path, key: key).close();
    expect(File('$path.damaged').existsSync(), isFalse);
  });
}
