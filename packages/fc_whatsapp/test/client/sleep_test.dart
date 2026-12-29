import 'dart:async';

import 'package:fc_whatsapp/src/api/closed.dart';
import 'package:fc_whatsapp/testing.dart';
import 'package:test/test.dart';

import '../support/matchers.dart';
import '../support/world.dart';

/// A phone that was asleep: time has passed, and no timer has noticed.
void main() {
  late World world;
  setUp(() async => world = await World.start());

  /// What had arrived before was read.
  Future<void> sleep(Duration duration) async {
    await world.time.settle(const Duration(milliseconds: 45));
    world.time.clock.advance(duration);
  }

  /// The phone wakes up and looks. [isOver] tells when it knows.
  ({bool Function() isOver}) look(ThisPhone phone) {
    var isOver = false;
    world.time
        .run(phone.client.checkConnection)
        .then((_) => isOver = true)
        .ignore();
    return (isOver: () => isOver);
  }

  int pingsOf(FakeWaConnection connection) =>
      connection.heard.where((stanza) => stanza.child('ping') != null).length;

  test('a connection that lives stays, for the price of one ping', () async {
    final phone = await world.linkedPhone();
    final running = await phone.online();
    final connection = world.server.lastConnection;
    await sleep(const Duration(hours: 8));

    final check = look(phone);
    await world.until(check.isOver);

    expect(pingsOf(connection), 1);
    expect(running.isOver, isFalse);
    expect(phone.leases, 0);
    await running.stop();
  });

  test('a connection that died without a word is given up', () async {
    final phone = await world.linkedPhone();
    final running = await phone.online();
    world.server.lastConnection.isSilent = true;
    await sleep(const Duration(hours: 8));

    final check = look(phone);
    await world.pass(const Duration(seconds: 5));
    expect(running.isOver, isFalse);
    await world.pass(const Duration(seconds: 1));

    expect(await running.why, closedAs(WaEnd.lost, 408));
    expect(check.isOver(), isTrue);
    expect(world.time.running, isEmpty);
  });

  test('a ping without an answer before the phone slept is enough', () async {
    final phone = await world.linkedPhone();
    final running = await phone.online();
    world.server.lastConnection.isSilent = true;
    await world.pass(const Duration(seconds: 35));
    expect(pingsOf(world.server.lastConnection), 1);
    await sleep(const Duration(minutes: 10));

    look(phone);

    expect(await running.why, closedAs(WaEnd.lost, 408));
    expect(pingsOf(world.server.lastConnection), 1);
  });

  test('a message without an answer is not waited for any longer', () async {
    final running = await world.talker();
    world.server.losesMessages = true;
    Object? failure;
    running
        .say(world.benjamin.address, 'Hello')
        .then(
          (_) {},
          onError: (Object error) {
            failure = error;
          },
        )
        .ignore();
    final connection = world.server.lastConnection;
    await world.until(
      () => connection.heard.any((stanza) => stanza.tag == 'message'),
    );
    await sleep(const Duration(minutes: 10));

    look(running.phone);

    await world.until(() => failure != null);
    expect('$failure', contains('unknown'));
    expect(running.isOver, isFalse);
    await running.stop();
  });

  test('a server that never accepts the phone is not waited for', () async {
    final phone = await world.linkedPhone();
    world.server.isMute = true;
    final running = phone.run();
    await world.until(
      () => world.server.connections.any(
        (connection) => connection.isSilent && connection.hasPayload,
      ),
    );
    look(phone);
    await world.time.settle();
    expect(running.isOver, isFalse, reason: 'it has some time left');
    await sleep(const Duration(minutes: 10));

    look(phone);

    expect(await running.why, closedAs(WaEnd.lost, 408));
    expect(world.time.running, isEmpty);
  });

  test('neither is a server that does not open the door', () async {
    final phone = await world.linkedPhone();
    final gate = world.server.door = Completer();
    addTearDown(gate.complete);
    final running = phone.run();
    await world.time.settle();
    expect(running.isOver, isFalse);
    await sleep(const Duration(minutes: 10));

    look(phone);

    expect(await running.why, closedAs(WaEnd.lost, 408));
    expect(world.time.running, isEmpty);
    expect(phone.leases, 0);
  });

  test('without a connection there is nothing to look at', () async {
    final phone = await world.linkedPhone();
    await phone.client.checkConnection();
    final running = await phone.online();
    await running.stop();
    await phone.client.checkConnection();
    expect(world.server.connections.where((it) => it.isOpen), isEmpty);
  });

  test('the phone does not fall asleep between two batches', () async {
    final phone = await world.linkedPhone();
    final device = world.eva.linked.single;
    for (var i = 0; i < 150; i++) {
      world.server.deliver(device, fakeNotification('something', id: 'n$i'));
    }
    final running = phone.run();
    await world.until(() => phone.conversation.handled.length == 100);
    await world.time.settle();
    expect(phone.leases, 1, reason: 'the rest was not asked for');

    await world.catchUp(() => device.queue.isEmpty);
    await world.catchUp(() => phone.leases == 0);
    await running.stop();
  });
}
