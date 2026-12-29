import 'package:fc_core/fc_core.dart' show CancelToken;
import 'package:fc_whatsapp/src/api/closed.dart';
import 'package:test/test.dart';

import '../support/matchers.dart';
import '../support/world.dart';

void main() {
  Future<void> unlink(World world, ThisPhone phone) async {
    var isOver = false;
    final unlinking = world.time.run(
      () => phone.client.unlink(CancelToken()).then((_) => isOver = true),
    );
    // At most as long as it waits for the server.
    await world.passUntil(() => isOver);
    await unlinking;
  }

  test('the server hears it over the connection there is', () async {
    final world = await World.start();
    final phone = await world.linkedPhone();
    final running = await phone.online();
    final before = world.server.connections.length;

    await unlink(world, phone);

    expect(world.eva.linked, isEmpty);
    expect(world.server.connections, hasLength(before));
    expect(phone.client.account, isNull);
    expect(phone.db.link.read(), isNull);
    // Whether the server or this phone ends it first is chance.
    expect((await running.why).end, anyOf(WaEnd.signedOut, WaEnd.lost));
    expect(world.time.running, isEmpty);
  });

  test('the server hears it over a connection of its own', () async {
    final world = await World.start();
    final phone = await world.linkedPhone();
    await unlink(world, phone);
    expect(world.eva.linked, isEmpty);
    expect(phone.client.account, isNull);
    expect(world.time.running, isEmpty);
    await world.until(() => world.server.open.isEmpty);
  });

  test('forgets everything also when nobody can be reached', () async {
    final world = await World.start();
    final phone = await world.linkedPhone();
    world.server.httpStatus = 503;
    await unlink(world, phone);
    expect(phone.db.link.read(), isNull);
    expect(world.time.running, isEmpty);
    expect(await phone.run().why, closedAs(WaEnd.signedOut));
  });

  test('forgets everything also when the server says nothing', () async {
    final world = await World.start();
    final phone = await world.linkedPhone();
    final running = await phone.online();
    world.server.lastConnection.isSilent = true;
    await unlink(world, phone);
    expect(phone.db.link.read(), isNull);
    expect(await running.why, closedAs(WaEnd.lost));
    expect(world.time.running, isEmpty);
  });

  test('closing ends the connection', () async {
    final world = await World.start();
    final phone = await world.linkedPhone();
    final running = await phone.online();
    await phone.client.close();
    expect(await running.why, closedAs(WaEnd.lost));
    expect(phone.client.account, isNull);
    expect(world.time.running, isEmpty);
    await world.until(() => world.server.open.isEmpty);
  });
}
