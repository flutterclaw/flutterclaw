import 'dart:io';

import 'package:fc_whatsapp/src/api/closed.dart';
import 'package:fc_whatsapp/src/import/version1_link.dart';
import 'package:fc_whatsapp/src/store/whatsapp_db.dart';
import 'package:fc_whatsapp/testing.dart';
import 'package:test/test.dart';

import '../support/matchers.dart';
import '../support/world.dart';
import 'version1_phone.dart';

void main() {
  late Directory folder;
  late Version1Phone old;

  setUp(() {
    folder = Directory.systemTemp.createTempSync('fc_version1_online_');
    old = Version1Phone(Directory('${folder.path}/whatsapp-auth'))
      ..writeCredentials();
  });
  tearDown(() => folder.deleteSync(recursive: true));

  WhatsAppDb takenOver() {
    final db = WhatsAppDb.memory();
    Version1Link.read(old.directory)!.writeTo(db);
    return db;
  }

  test(
    'after the update the phone signs in with the link of version 1',
    () async {
      final world = await World.start();
      // WhatsApp still knows the device that version 1 linked.
      final account = world.server.addAccount(Version1Phone.number);
      account.devices[12] = FakeWaDevice(
        account,
        12,
        registrationId: Version1Phone.registrationId,
        identity: old.identity.publicKey,
        signedKey: (id: 1, value: old.signedPreKey.publicKey),
        signature: old.signature,
        noiseKey: old.noise.publicKey,
      );
      final phone = world.phone(db: takenOver());

      final running = await phone.online();

      expect(running.ready.single.number, Version1Phone.number);
      await running.stop();
    },
  );

  test('a link that WhatsApp has ended asks to be linked again', () async {
    final world = await World.start();
    world.server.addAccount(Version1Phone.number);
    final phone = world.phone(db: takenOver());

    final running = phone.run();

    expect(await running.why, closedAs(WaEnd.signedOut));
    expect(phone.client.account, isNull);
  });
}
