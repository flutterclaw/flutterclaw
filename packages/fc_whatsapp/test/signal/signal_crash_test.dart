import 'dart:io';
import 'dart:typed_data';

import 'package:fc_whatsapp/src/crypto/primitives.dart';
import 'package:fc_whatsapp/src/signal/signal_failure.dart';
import 'package:fc_whatsapp/src/signal/signal_messages.dart';
import 'package:fc_whatsapp/src/signal/signal_sessions.dart';
import 'package:fc_whatsapp/src/store/whatsapp_db.dart';
import 'package:fc_whatsapp/src/wire/address.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'party.dart';

void main() {
  const ana = WaAddress('34600000001', device: 2);
  late Party ben;
  setUp(() => ben = Party(const WaAddress('34600000002', device: 5)));
  late Directory folder;
  late String path;
  final key = randomBytes(32);

  setUp(() {
    folder = Directory.systemTemp.createTempSync('signal');
    path = p.join(folder.path, 'whatsapp.db');
  });
  tearDown(() => folder.deleteSync(recursive: true));

  /// Copies the files while they are open, which is what a crash leaves.
  WhatsAppDb crashed(int number) {
    final copy = p.join(folder.path, 'after$number.db');
    for (final suffix in ['', '-wal']) {
      final file = File('$path$suffix');
      if (file.existsSync()) file.copySync('$copy$suffix');
    }
    return WhatsAppDb.open(copy, key: key);
  }

  Uint8List ratchetKeyOf(EncryptedMessage message) => message.isPreKey
      ? PreKeySignalMessage.read(message.bytes).message.ratchetKey
      : SignalMessage.read(message.bytes).ratchetKey;

  int counterOf(EncryptedMessage message) => message.isPreKey
      ? PreKeySignalMessage.read(message.bytes).message.counter
      : SignalMessage.read(message.bytes).counter;

  test('no key of a message that left is used again', () {
    final db = WhatsAppDb.open(path, key: key);
    addTearDown(db.close);
    final disk = Party(ana, db: db);
    disk.sessions.begin(ben.address, ben.bundle());
    final seen = <String>{};
    for (var i = 0; i < 6; i++) {
      final message = disk.write(ben, 'before $i');
      seen.add('${ratchetKeyOf(message)} ${counterOf(message)}');
      final again = Party(ana, db: crashed(i), identity: disk.identity);
      addTearDown(again.db.close);
      final next = again.write(ben, 'after $i');
      expect(seen, isNot(contains('${ratchetKeyOf(next)} ${counterOf(next)}')));
      expect(ben.read(disk, message), 'before $i');
      if (i == 2) disk.read(ben, ben.write(disk, 'answer'));
    }
  });

  test('a transaction that did not end leaves both parts out', () {
    final db = WhatsAppDb.open(path, key: key);
    addTearDown(db.close);
    final disk = Party(ana, db: db);
    ben.sessions.begin(ana, disk.bundle());
    final message = ben.write(disk, 'Hello');
    expect(
      () => db.transaction(() {
        expect(disk.read(ben, message), 'Hello');
        throw const FormatException();
      }),
      throwsFormatException,
    );
    final again = Party(ana, db: crashed(1), identity: disk.identity);
    addTearDown(again.db.close);
    expect(again.sessions.has(ben.address), isFalse);
    expect(again.read(ben, message), 'Hello');
    // What was decrypted and committed is a duplicate for ever.
    expect(disk.read(ben, message), 'Hello');
    final third = Party(ana, db: crashed(2), identity: disk.identity);
    addTearDown(third.db.close);
    expect(() => third.read(ben, message), failsWith(SignalTrouble.duplicate));
  });
}
