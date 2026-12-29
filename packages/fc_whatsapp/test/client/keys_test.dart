import 'package:fc_whatsapp/src/store/whatsapp_db.dart';
import 'package:fc_whatsapp/src/wire/node.dart';
import 'package:fc_whatsapp/testing.dart';
import 'package:test/test.dart';

import '../support/world.dart';

void main() {
  test('brings new keys when few are left', () async {
    final world = await World.start();
    final phone = await world.linkedPhone();
    final device = world.eva.linked.single;
    final all = device.keys.keys.toList();
    _leave(device, 6);
    await (await phone.online()).stop();
    expect(device.uploads, 1);

    _leave(device, 5);
    await (await phone.online()).stop();
    expect(device.uploads, 2);
    expect(device.keys, hasLength(817));
    // No key goes to the server twice.
    expect(device.keys.keys.skip(5).toSet().intersection(all.toSet()), isEmpty);
  });

  test('brings new keys when the server says so', () async {
    final world = await World.start();
    final phone = await world.linkedPhone();
    final running = await phone.online();
    final device = world.eva.linked.single;
    for (final id in ['one', 'two']) {
      world.server.deliver(
        device,
        fakeNotification(
          'encrypt',
          id: id,
          children: const [
            WaNode('count', attributes: {'value': '4'}),
          ],
        ),
      );
    }

    await world.until(() => device.uploads > 1);
    await world.time.settle();
    expect(device.uploads, 2);
    expect(device.queue, isEmpty);
    expect(phone.conversation.handled, isEmpty);
    await running.stop();
  });

  test('comes online also when the server does not want its keys', () async {
    final world = await World.start();
    final phone = await world.linkedPhone();
    world.server.queryRefusals['encrypt'] = 500;
    final running = await phone.online();
    expect(running.ready, hasLength(1));
    await running.stop();
  });

  test('brings everything again when the server has lost it', () async {
    final world = await World.start();
    final phone = await world.linkedPhone();
    final device = world.eva.linked.single..uploads = 0;
    final running = await phone.online();
    await world.until(() => device.uploads == 1);
    await running.stop();
  });

  test('renews the signed key after a month, and keeps the old one', () async {
    final world = await World.start();
    final phone = await world.linkedPhone();
    final device = world.eva.linked.single;
    final old = device.signedKey.id;
    world.time.clock.advance(const Duration(days: 29));
    var running = await phone.online();
    await world.until(() => _hasAskedForDigest(world));
    await world.time.settle();
    expect(device.signedKey.id, old);
    await running.stop();

    world.time.clock.advance(const Duration(days: 2));
    running = await phone.online();
    await world.until(() => device.signedKey.id != old);
    // Somebody can still have taken the old one just before.
    expect(phone.db.preKeys.findSigned(old), isNotNull);
    await running.stop();
  });

  test('keys that never reached the server are brought again', () async {
    final db = WhatsAppDb.memory();
    final world = await World.start();
    final phone = world.phone(db: db);
    expect(phone.client.account, isNull);
    final first = db.preKeys.toUpload(3);
    expect(db.preKeys.toUpload(3).map((k) => k.id), first.map((k) => k.id));
    expect(
      db.preKeys.toUpload(3, after: first.last.id).first.id,
      greaterThan(first.last.id),
    );
  });
}

bool _hasAskedForDigest(World world) => world.server.lastConnection.heard.any(
  (stanza) => stanza.child('digest') != null,
);

void _leave(FakeWaDevice device, int count) {
  for (final id in device.keys.keys.skip(count).toList()) {
    device.keys.remove(id);
  }
}
