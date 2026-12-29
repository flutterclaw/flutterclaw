import 'dart:async';

import 'package:fc_whatsapp/src/api/closed.dart';
import 'package:fc_whatsapp/src/wire/node.dart';
import 'package:fc_whatsapp/testing.dart';
import 'package:test/test.dart';

import '../support/matchers.dart';
import '../support/world.dart';

void main() {
  test('signs in, and says when it is ready to receive', () async {
    final world = await World.start();
    final phone = await world.linkedPhone();
    final running = await phone.online();

    expect(running.ready.single.number, evasNumber);
    expect(phone.conversation.link!.lid, world.eva.lidAddress.withDevice(1));
    final heard = world.server.lastConnection.heard;
    expect(heard.first.child('count'), isNotNull);
    expect(heard[1].child('active'), isNotNull);
    await running.stop();
  });

  test('comes back after the connection got lost', () async {
    final world = await World.start();
    final phone = await world.linkedPhone();
    final first = await phone.online();
    await world.server.lastConnection.close();
    expect(await first.why, closedAs(WaEnd.lost));
    expect(world.time.running, isEmpty);

    // What came meanwhile waits for it.
    final device = world.eva.linked.single;
    world.server.deliver(device, fakeNotification('something', id: 'missed'));
    final second = await phone.online();
    await world.until(() => device.queue.isEmpty);
    expect(phone.conversation.handled.single['id'], 'missed');
    // The server said by which way it wants to be reached.
    expect(world.server.lastConnection.routingInfo, isNotNull);
    await second.stop();
  });

  test('stays connected when the way to the server cannot be stored', () async {
    final world = await World.start();
    final phone = await world.linkedPhone();
    // As on a phone whose storage is full.
    phone.db.run('''
      CREATE TRIGGER full BEFORE INSERT ON facts WHEN NEW.name = 'link'
      BEGIN SELECT RAISE(ABORT, 'full'); END
    ''');
    final running = await phone.online();
    expect(running.isOver, isFalse);
    await running.stop();
  });

  test('nothing is left when it is stopped', () async {
    final world = await World.start();
    final phone = await world.linkedPhone();
    final running = await phone.online();

    await running.stop();

    expect(world.time.running, isEmpty);
    expect(phone.leases, 0);
    await world.until(() => world.server.open.isEmpty);
  });

  test('nothing is left when it is stopped while it connects', () async {
    final world = await World.start();
    final phone = await world.linkedPhone();
    // Stops at every moment of the way.
    for (var moment = 0; moment < 12; moment++) {
      final running = phone.run();
      for (var i = 0; i < moment; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      await running.stop();
      expect(world.time.running, isEmpty, reason: 'after $moment');
      expect(phone.leases, 0);
      await world.until(() => world.server.open.isEmpty);
    }
  });

  test('a server that does not say anything any more is noticed', () async {
    final world = await World.start();
    final phone = await world.linkedPhone();
    final running = await phone.online();
    await world.pass(const Duration(minutes: 3));
    expect(running.isOver, isFalse);
    world.server.lastConnection.isSilent = true;

    await world.pass(const Duration(seconds: 50));

    expect(await running.why, closedAs(WaEnd.lost, 408));
    expect(world.time.running, isEmpty);
    await world.until(() => world.server.open.isEmpty);
  });

  test('wakes the phone twice a minute at most', () async {
    final world = await World.start();
    final phone = await world.linkedPhone();
    final running = await phone.online();
    world.time.forget();

    await world.pass(const Duration(minutes: 10));

    expect(world.time.wakes.length, lessThanOrEqualTo(20));
    await running.stop();
  });

  test('takes what waited in batches, and asks when one is done', () async {
    final world = await World.start();
    final phone = await world.linkedPhone();
    final device = world.eva.linked.single;
    for (var i = 0; i < 250; i++) {
      world.server.deliver(device, fakeNotification('something', id: 'n$i'));
    }
    final gate = phone.conversation.gate = Completer();
    final running = phone.run();
    await world.until(() => phone.conversation.handled.length == 100);

    // They are not dealt with, so there is no room for more.
    await world.pass(const Duration(seconds: 3));
    expect(phone.conversation.handled, hasLength(100));
    expect(phone.leases, 1);
    gate.complete();

    for (final count in [200, 250]) {
      await world.pass(const Duration(milliseconds: 200));
      await world.until(() => phone.conversation.handled.length >= count);
    }
    expect(phone.conversation.handled.map((stanza) => stanza['id']), [
      for (var i = 0; i < 250; i++) 'n$i',
    ]);
    await world.pass(const Duration(milliseconds: 200));
    expect(device.queue, isEmpty);
    expect(device.isCatchingUp, isFalse);
    expect(phone.leases, 0);
    await running.stop();
  });

  test('what was not dealt with comes again', () async {
    final world = await World.start();
    final phone = await world.linkedPhone();
    final device = world.eva.linked.single;
    phone.conversation.isBroken = true;
    final first = await phone.online();
    world.server.deliver(device, fakeNotification('something', id: 'again'));
    await world.until(() => phone.conversation.handled.isNotEmpty);
    await world.time.settle();
    expect(device.queue, hasLength(1));
    await first.stop();

    phone.conversation.isBroken = false;
    final second = await phone.online();
    await world.until(() => device.queue.isEmpty);
    expect(phone.conversation.handled, hasLength(2));
    await second.stop();
  });

  test('work that does not end does not keep the phone awake', () async {
    final world = await World.start();
    final phone = await world.linkedPhone();
    final running = await phone.online();
    phone.conversation.gate = Completer();
    world.server.deliver(
      world.eva.linked.single,
      fakeNotification('something', id: 'slow'),
    );
    await world.until(() => phone.conversation.handled.isNotEmpty);
    expect(phone.leases, 1);

    running.cancel.cancel('stop');
    await world.time.settle();
    expect(running.isOver, isFalse);
    await world.passUntil(() => running.isOver);
    expect(world.time.running, isEmpty);
  });

  group('fetch', () {
    test('returns when nothing waits any more', () async {
      final world = await World.start();
      final phone = await world.linkedPhone();
      final device = world.eva.linked.single;
      for (var i = 0; i < 3; i++) {
        world.server.deliver(device, fakeNotification('something', id: 'n$i'));
      }
      final fetching = phone.fetch();
      await world.until(() => phone.conversation.handled.length == 3);
      await world.pass(const Duration(milliseconds: 100));
      await world.until(() => fetching.isOver);

      expect(fetching.failure, isNull);
      expect(device.queue, isEmpty);
      expect(world.time.running, isEmpty);
      await world.until(() => world.server.open.isEmpty);
    });

    test('returns at once when nothing waited', () async {
      final world = await World.start();
      final phone = await world.linkedPhone();
      final fetching = phone.fetch();
      await world.until(() => fetching.isOver);
      expect(fetching.failure, isNull);
      expect(world.time.running, isEmpty);
    });
  });

  test('answers when the server asks whether it is there', () async {
    final world = await World.start();
    final phone = await world.linkedPhone();
    final running = await phone.online();
    final connection = world.server.lastConnection
      ..send(
        const WaNode(
          'iq',
          attributes: {
            'id': 'there',
            'from': 's.whatsapp.net',
            'type': 'get',
            'xmlns': 'urn:xmpp:ping',
          },
        ),
      );
    await world.until(() => connection.heard.any((s) => s['id'] == 'there'));
    final answer = connection.heard.firstWhere((s) => s['id'] == 'there');
    expect(answer['type'], 'result');
    await running.stop();
  });

  test('two connections at once are refused here already', () async {
    final world = await World.start();
    final phone = await world.linkedPhone();
    final running = await phone.online();
    final second = phone.run();
    await world.until(() => second.isOver);
    expect(second.failure, isStateError);
    expect(running.isOver, isFalse);
    await running.stop();
  });
}
