import 'package:fc_whatsapp/src/api/closed.dart';
import 'package:fc_whatsapp/src/api/linking.dart';
import 'package:fc_whatsapp/src/wire/node.dart';
import 'package:fc_whatsapp/testing.dart';
import 'package:test/test.dart';

import '../support/world.dart';

void main() {
  test('links with a picture, and brings the keys to the server', () async {
    final world = await World.start();
    final phone = world.phone();
    final linking = phone.link(const WaLinkByQr());

    final qr = await linking.next<WaShowQr>();
    expect(qr.text, startsWith('https://wa.me/settings/linked_devices#2@ref-'));
    expect(qr.until, DateTime.utc(2027, 1, 1, 9, 1));
    expect(phone.client.account, isNull);

    await world.eva.phone.scan(qr.text);
    final account = await linking.end;

    expect(account.number, evasNumber);
    expect(account.aliases, hasLength(1));
    expect(linking.steps.whereType<WaLinking>(), hasLength(1));
    expect(phone.client.account!.number, evasNumber);
    final device = world.eva.linked.single;
    expect(device.keys, hasLength(812));
    expect(device.identity, phone.db.link.read()!.identity.publicKey);
    // Nobody is there yet who could read a message.
    expect(device.isActive, isFalse);
    expect(world.time.running, isEmpty);
    await world.until(() => world.server.open.isEmpty);
  });

  test('shows another picture when the time of one is over', () async {
    final world = await World.start();
    world.server.refCount = 3;
    final linking = world.phone().link(const WaLinkByQr());

    final first = await linking.next<WaShowQr>();
    await world.pass(const Duration(seconds: 59));
    expect(linking.steps, hasLength(1));
    await world.pass(const Duration(seconds: 1));
    final second = await linking.next<WaShowQr>();
    expect(second.text, isNot(first.text));
    expect(second.until, DateTime.utc(2027, 1, 1, 9, 1, 20));
    await world.pass(const Duration(seconds: 20));
    await linking.next<WaShowQr>();
    await world.pass(const Duration(seconds: 20));

    await expectLater(
      linking.end,
      throwsA(isA<WaClosed>().having((e) => e.end, 'end', WaEnd.linkExpired)),
    );
    expect(world.time.running, isEmpty);
    await world.until(() => world.server.open.isEmpty);
  });

  test('gives up a secret that the server wants to be renewed', () async {
    final world = await World.start();
    final linking = world.phone().link(const WaLinkByQr());
    final old = await linking.next<WaShowQr>();

    world.server.lastConnection.send(
      fakeNotification(
        'companion_reg_refresh',
        id: 'refresh',
        children: const [WaNode('pair-device-rotate-qr')],
      ),
    );
    final fresh = await linking.next<WaShowQr>();
    expect(_partsOf(fresh)..removeAt(3), _partsOf(old)..removeAt(3));
    expect(_partsOf(fresh)[3], isNot(_partsOf(old)[3]));
    expect(fresh.until, old.until);

    await world.eva.phone.scan(fresh.text);
    expect((await linking.end).number, evasNumber);
  });

  test('takes nobody for the owner who does not know the secret', () async {
    final world = await World.start();
    final phone = world.phone();
    final linking = phone.link(const WaLinkByQr());
    final qr = await linking.next<WaShowQr>();
    final parts = _partsOf(qr);
    parts[3] = '${'A' * 43}=';

    // The phone of the owner gets the end of the connection as its answer.
    await world.eva.phone.scan('https://x#${parts.join(',')}');

    await expectLater(
      linking.end,
      throwsA(isA<WaClosed>().having((e) => e.end, 'end', WaEnd.linkExpired)),
    );
    expect(phone.db.link.read(), isNull);
    expect(world.eva.linked, isEmpty);
  });

  test('a link that works stays until the new one does', () async {
    final world = await World.start();
    final phone = await world.linkedPhone();
    final before = phone.db.link.read()!;

    final linking = phone.link(const WaLinkByQr());
    await linking.next<WaShowQr>();
    await linking.leave();
    expect(phone.client.account!.number, evasNumber);
    expect(phone.db.link.read()!.noise.publicKey, before.noise.publicKey);

    final again = phone.link(const WaLinkByQr());
    await world.benjamin.phone.scan((await again.next<WaShowQr>()).text);
    expect((await again.end).number, benjaminsNumber);
    expect(phone.client.account!.number, benjaminsNumber);
  });
}

List<String> _partsOf(WaShowQr qr) => qr.text.split('#').last.split(',');
