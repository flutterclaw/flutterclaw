import 'package:fc_whatsapp/src/wire/node.dart';
import 'package:fc_whatsapp/testing.dart';
import 'package:test/test.dart';

import '../support/world.dart';

void main() {
  late World world;
  setUp(() async => world = await World.start());

  /// The questions of this kind that the first linked phone of Eva asked.
  int asked(String xmlns) => world.eva.linked.first.connection!.heard
      .where((stanza) => stanza['xmlns'] == xmlns && stanza['type'] == 'get')
      .length;

  Future<void> settled() => world.until(
    () => world.eva.linked.every((device) => device.queue.isEmpty),
  );

  test('devices are asked for once, and again when they change', () async {
    final eva = await world.talker();
    await eva.say(world.benjamin.address, 'one');
    await eva.say(world.benjamin.address, 'two');
    expect(asked('usync'), 1);

    final ben = await world.talker(world.benjamin);
    world.server.tellOfDevices(world.benjamin);
    await settled();
    await eva.say(world.benjamin.address, 'three');
    await ben.has(1);
    expect(ben.texts, ['three']);
    expect(asked('usync'), 2);
  });

  test('a new device is noticed by the answer of the server', () async {
    final eva = await world.talker();
    await eva.say(world.benjamin.address, 'one');
    final ben = await world.talker(world.benjamin);
    await eva.say(world.benjamin.address, 'two');
    await eva.say(world.benjamin.address, 'three');
    await ben.has(1);
    expect(ben.texts, ['three']);
  });

  test('another device of the owner gets what this one writes', () async {
    final eva = await world.talker();
    final tablet = await world.talker();
    await eva.say(world.benjamin.address, 'Hello');
    await tablet.has(1);
    final got = tablet.messages.single;
    expect(got.key.isOurs, isTrue);
    expect(got.key.chat, world.benjamin.address.chatId);
    expect(got.isFromThisDevice, isFalse);
    await tablet.say(world.eva.address, 'A note');
    await eva.has(1);
    expect(eva.messages.single.key.chat, world.eva.address.chatId);
  });

  test('a device that is gone gets nothing more', () async {
    final eva = await world.talker();
    await world.talker(world.benjamin);
    await eva.say(world.benjamin.address, 'one');
    final gone = world.benjamin.linked.single;
    world.server
      ..removeDevice(gone)
      ..tellOfDevices(world.benjamin, removed: gone);
    await settled();
    await eva.say(world.benjamin.address, 'two');
    final last = world.eva.linked.single.connection!.heard.lastWhere(
      (stanza) => stanza.tag == 'message',
    );
    final to = last.child('participants')!.children.map((one) => one['jid']);
    expect(to, isNot(contains(gone.address.jid)));
    expect(eva.phone.db.sessions.contains(gone.lidAddress), isFalse);
  });

  test('somebody has a new phone', () async {
    final trip = world.server.addGroup('Trip', [world.eva, world.benjamin]);
    final eva = await world.talker();
    await eva.say(world.benjamin.address, 'one');
    await eva.say(trip.id, 'one');
    world.benjamin.phone.say(world.eva.address, 'answer');
    await eva.has(1);
    expect(world.eva.tokensGiven, hasLength(1));

    world.server.changePhone(world.benjamin);
    await settled();
    await eva.say(world.benjamin.address, 'two');
    expect(world.benjamin.phone.received.single.message.content.text, 'two');
    // The new phone has to know that this account trusts its owner.
    await world.until(() => world.eva.tokensGiven.length == 2);
    world.benjamin.phone.say(world.eva.address, 'I am back');
    await eva.has(2);
    world.benjamin.phone.say(trip.id, 'Here as well');
    await eva.has(3);
    expect(eva.texts, ['answer', 'I am back', 'Here as well']);
  });

  test('somebody has a new phone and nobody said so', () async {
    final eva = await world.talker();
    await eva.say(world.benjamin.address, 'one');
    world.benjamin.phone.say(world.eva.address, 'answer');
    await eva.has(1);
    world.eva.linked.single.connection!.isSilent = true;
    world.server.changePhone(world.benjamin);
    world.eva.linked.single.connection!.isSilent = false;
    world.benjamin.phone.say(world.eva.address, 'I am back');
    await eva.has(2);
    await eva.say(world.benjamin.address, 'two');
    expect(world.benjamin.phone.received.single.message.content.text, 'two');
  });

  group('trust', () {
    test('is given once a week and shown when there is some', () async {
      final eva = await world.talker();
      final connection = world.eva.linked.single.connection!;
      WaNode lastMessage() =>
          connection.heard.lastWhere((stanza) => stanza.tag == 'message');

      await eva.say(world.benjamin.address, 'one');
      await eva.say(world.benjamin.address, 'two');
      expect(lastMessage().child('tctoken'), isNull);
      await world.until(() => world.eva.tokensGiven.isNotEmpty);

      final ben = await world.talker(world.benjamin);
      await ben.say(world.eva.address, 'answer');
      await eva.has(1);
      await settled();
      await eva.say(world.benjamin.address, 'three');
      expect(lastMessage().child('tctoken')!.bytes, world.benjamin.token);
      expect(world.eva.tokensGiven, [world.benjamin]);

      world.time.clock.advance(const Duration(days: 8));
      await eva.say(world.benjamin.address, 'four');
      await world.until(() => world.eva.tokensGiven.length == 2);
      expect(lastMessage().child('tctoken'), isNotNull);

      world.time.clock.advance(const Duration(days: 30));
      await eva.say(world.benjamin.address, 'five');
      expect(lastMessage().child('tctoken'), isNull);
    });

    test('of somebody else counts for nobody but them', () async {
      final eva = await world.talker();
      world.server.deliver(
        world.eva.linked.single,
        fakeNotification(
          'privacy_token',
          id: 'own',
          from: world.eva.address.jid,
          children: [
            WaNode(
              'tokens',
              children: [
                WaNode.bytes(
                  'token',
                  fakeBytes(8),
                  attributes: const {'type': 'trusted_contact', 't': '1'},
                ),
              ],
            ),
          ],
        ),
      );
      await settled();
      expect(eva.phone.db.select('SELECT * FROM trust_tokens'), isEmpty);
    });
  });
}
