import 'dart:typed_data';

import 'package:fc_whatsapp/src/proto/message.dart';
import 'package:fc_whatsapp/src/wire/node.dart';
import 'package:fc_whatsapp/testing.dart';
import 'package:test/test.dart';

import '../support/world.dart';

/// Forgets how to decrypt what others write to [phone].
void forgetKeys(ThisPhone phone) => phone.db
  ..run('DELETE FROM sessions')
  ..run('DELETE FROM group_keys');

void main() {
  late World world;
  setUp(() async => world = await World.start());

  /// The receipts of this type that the linked phone of Eva sent.
  List<WaNode> receipts(String type) => [
    for (final stanza in world.eva.linked.single.connection!.heard)
      if (stanza.tag == 'receipt' && stanza['type'] == type) stanza,
  ];

  test('asks for a message again that it cannot read', () async {
    final eva = await world.talker();
    world.benjamin.phone.say(world.eva.address, 'one');
    await eva.has(1);
    await eva.say(world.benjamin.address, 'so that the session is settled');

    forgetKeys(eva.phone);
    world.benjamin.phone.say(world.eva.address, 'two');
    await eva.has(2);
    expect(eva.texts, ['one', 'two']);
    final asked = receipts('retry').single;
    expect(asked.child('retry')!['count'], '1');
    expect(asked.child('keys'), isNotNull);
    await eva.say(world.benjamin.address, 'three');
    world.benjamin.phone.say(world.eva.address, 'four');
    await eva.has(3);
    expect(world.benjamin.phone.unreadable, isEmpty);
  });

  test('asks for a message of a group again', () async {
    final trip = world.server.addGroup('Trip', [world.eva, world.benjamin]);
    final eva = await world.talker();
    world.benjamin.phone.say(trip.id, 'one');
    await eva.has(1);
    forgetKeys(eva.phone);
    world.benjamin.phone.say(trip.id, 'two');
    await eva.has(2);
    world.benjamin.phone.say(trip.id, 'three');
    await eva.has(3);
    expect(eva.texts, ['one', 'two', 'three']);
  });

  test('gives up some time', () async {
    final eva = await world.talker();
    final device = world.eva.linked.single;
    for (var i = 0; i < 8; i++) {
      world.server.deliver(
        device,
        WaNode(
          'message',
          attributes: {
            'id': 'NONSENSE',
            'from': world.benjamin.address.jid,
            't': '${world.time.clock.now().millisecondsSinceEpoch ~/ 1000}',
            'type': 'text',
          },
          children: [
            WaNode.bytes(
              'enc',
              fakeBytes(80),
              attributes: const {'v': '2', 'type': 'msg'},
            ),
          ],
        ),
      );
      await world.until(() => device.queue.isEmpty);
    }
    expect(receipts('retry'), hasLength(5));
    expect(eva.messages, isEmpty);
  });

  test('writes again to a phone that could not read it', () async {
    final eva = await world.talker();
    final ben = world.benjamin.phone;
    await eva.say(world.benjamin.address, 'one');
    ben.say(world.eva.address, 'the session is settled');
    await eva.has(1);
    ben.forgetSessions();
    await eva.say(world.benjamin.address, 'two', id: 'SECOND');
    expect(ben.unreadable, ['SECOND']);

    void ask(int count) => world.server.deliver(
      world.eva.linked.single,
      WaNode(
        'receipt',
        attributes: {
          'id': 'SECOND',
          'from': world.benjamin.address.jid,
          'type': 'retry',
        },
        children: [
          WaNode('retry', attributes: {'count': '$count', 'id': 'SECOND'}),
        ],
      ),
    );
    ask(1);
    await world.until(() => ben.unreadable.length == 2);
    // Without keys of the other side it gets new ones from the server.
    ask(2);
    await world.until(() => ben.received.length == 2);
    expect(ben.received.last.message.content.text, 'two');

    for (var i = 3; i < 12; i++) {
      ask(i);
    }
    final device = world.eva.linked.single;
    await world.until(() => device.queue.isEmpty);
    await eva.say(world.benjamin.address, 'three');
    expect(ben.received.where((one) => one.id == 'SECOND'), hasLength(4));
  });

  test('two clients find to each other again', () async {
    final eva = await world.talker();
    final ben = await world.talker(world.benjamin);
    await eva.say(world.benjamin.address, 'one');
    await ben.has(1);
    await ben.say(world.eva.address, 'two');
    await eva.has(1);
    forgetKeys(ben.phone);
    await eva.say(world.benjamin.address, 'three');
    await eva.say(world.benjamin.address, 'four');
    await ben.has(3);
    expect(ben.texts, unorderedEquals(['one', 'three', 'four']));
    await ben.say(world.eva.address, 'five');
    await eva.has(2);
  });

  test('a member of a group gets a message again', () async {
    final trip = world.server.addGroup('Trip', [world.eva, world.benjamin]);
    final eva = await world.talker();
    final ben = await world.talker(world.benjamin);
    await eva.say(trip.id, 'one');
    await ben.has(1);
    forgetKeys(ben.phone);
    await eva.say(trip.id, 'two');
    await ben.has(2);
    await eva.say(trip.id, 'three');
    await ben.has(3);
    expect(ben.texts, ['one', 'two', 'three']);
    expect(ben.messages[1].key.chat, trip.id.chatId);
  });

  test('one receipt can ask for several messages', () async {
    final eva = await world.talker();
    final ben = world.benjamin.phone;
    await eva.say(world.benjamin.address, 'one');
    ben.say(world.eva.address, 'the session is settled');
    await eva.has(1);
    ben.forgetSessions();
    for (final id in ['A', 'B', 'C']) {
      await eva.say(world.benjamin.address, id, id: id);
    }
    expect(ben.unreadable, ['A', 'B', 'C']);
    world.server.deliver(
      world.eva.linked.single,
      WaNode(
        'receipt',
        attributes: {
          'id': 'A',
          'from': world.benjamin.address.jid,
          'type': 'retry',
        },
        children: const [
          WaNode('retry', attributes: {'count': '2', 'id': 'A'}),
          WaNode(
            'list',
            children: [
              WaNode('item', attributes: {'id': 'B'}),
              WaNode('item', attributes: {'id': 'C'}),
              WaNode('item', attributes: {'id': 'unknown'}),
              WaNode('item'),
            ],
          ),
        ],
      ),
    );
    await world.until(() => ben.received.length == 4);
    expect(ben.received.skip(1).map((one) => one.id), ['A', 'B', 'C']);
  });

  test('the phone of the owner gets a message to a group again', () async {
    final trip = world.server.addGroup('Trip', [world.eva, world.benjamin]);
    final eva = await world.talker();
    final phone = world.eva.phone;
    await eva.say(trip.id, 'one');
    phone.forgetSessions();
    await eva.say(trip.id, 'two', id: 'SECOND');
    expect(phone.unreadable, ['SECOND']);
    world.server.deliver(
      world.eva.linked.single,
      WaNode(
        'receipt',
        attributes: {
          'id': 'SECOND',
          'from': trip.id.jid,
          'participant': world.eva.lidAddress.jid,
          'type': 'retry',
        },
        children: const [
          WaNode('retry', attributes: {'count': '2', 'id': 'SECOND'}),
        ],
      ),
    );
    await world.until(() => phone.received.length == 2);
    // It is told that a device of its owner wrote it, as for any other chat.
    expect(phone.received.last.isWrapped, isTrue);
    expect(phone.received.last.chat, trip.id);
    await eva.say(trip.id, 'three');
    expect(phone.received.last.message.content.text, 'three');
  });

  test('a receipt says only what is known', () async {
    final eva = await world.talker();
    // The encryption of a version that does not exist yet.
    world.server.deliver(
      world.eva.linked.single,
      WaNode(
        'message',
        attributes: {
          'id': 'FUTURE',
          'from': world.benjamin.address.jid,
          'type': 'text',
          't': '${world.time.clock.now().millisecondsSinceEpoch ~/ 1000}',
        },
        children: [
          WaNode.bytes(
            'enc',
            Uint8List(80)..[0] = 0x44,
            attributes: const {'v': '2', 'type': 'msg'},
          ),
        ],
      ),
    );
    await world.until(() => receipts('retry').isNotEmpty);
    expect(eva.messages, isEmpty);
    final retry = receipts('retry').single.child('retry')!;
    expect(retry.attributes, isNot(contains('error')));
  });

  test('nobody gets a message that was for somebody else', () async {
    final clara = world.server.addAccount('12025550103', name: 'Clara');
    final eva = await world.talker();
    await eva.say(clara.address, 'Hello Clara');
    clara.phone.say(world.eva.address, 'Hello Eva');
    await eva.has(1);
    await eva.say(world.benjamin.address, 'A secret', id: 'SECRET');
    final before = eva.phone.db.sessions.read(clara.lidAddress);
    world.server.deliver(
      world.eva.linked.single,
      WaNode(
        'receipt',
        attributes: {
          'id': 'SECRET',
          'from': clara.address.jid,
          'type': 'retry',
        },
        children: const [
          WaNode('retry', attributes: {'count': '3', 'id': 'SECRET'}),
        ],
      ),
    );
    await world.until(() => world.eva.linked.single.queue.isEmpty);
    expect(clara.phone.received, hasLength(1));
    // Asking changes nothing about the session either.
    expect(eva.phone.db.sessions.read(clara.lidAddress), before);
  });

  test('the same stanza twice is one message', () async {
    final eva = await world.talker();
    final ben = await world.talker(world.benjamin);
    final device = world.eva.linked.single;
    // Nothing is taken away from the queue, as if no receipt arrived.
    device.connection!.isSilent = true;
    await ben.say(world.eva.address, 'Only once');
    final stanza = device.queue
        .map((waiting) => waiting.stanza)
        .singleWhere((stanza) => stanza.tag == 'message');
    device.connection!.isSilent = false;
    for (var i = 0; i < 2; i++) {
      device.connection!.send(stanza);
    }
    await eva.has(1);
    await world.until(() => receipts('inactive').length == 2);
    expect(eva.texts, ['Only once']);
  });

  test('a message with an unknown form is over', () async {
    final eva = await world.talker();
    world.benjamin.phone.write(world.eva.address, const Message(choice: 'x'));
    world.benjamin.phone.say(world.eva.address, 'Hello');
    await eva.has(1);
    expect(eva.texts, ['Hello']);
    await world.until(() => world.eva.linked.single.queue.isEmpty);
  });
}
