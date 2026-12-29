import 'package:fc_whatsapp/src/api/messages.dart';
import 'package:fc_whatsapp/src/proto/message.dart';
import 'package:fc_whatsapp/src/proto/message_context.dart';
import 'package:fc_whatsapp/src/proto/message_control.dart';
import 'package:fc_whatsapp/testing.dart';
import 'package:test/test.dart';

import '../support/world.dart';

void main() {
  late World world;
  setUp(() async => world = await World.start());

  test('two people write to each other', () async {
    final eva = await world.talker();
    final ben = world.benjamin.phone;

    ben.say(world.eva.address, 'Hello Eva');
    await eva.has(1);
    final got = eva.messages.single;
    expect(got.text, 'Hello Eva');
    expect(got.senderName, 'Benjamin');
    expect(got.key.chat, world.benjamin.address.chatId);
    expect(got.key.sender, world.benjamin.address.chatId);
    expect(got.key.isOurs, isFalse);
    expect(got.senderAliases, {world.benjamin.lidAddress.chatId});

    final sent = await eva.say(world.benjamin.address, 'Hello Benjamin');
    expect(ben.received.single.message.content.text, 'Hello Benjamin');
    expect(ben.received.single.id, sent.key.id);
    // Her own phone shows it as well, in the right chat.
    final onPhone = world.eva.phone.received.last;
    expect(onPhone.message.text, 'Hello Benjamin');
    expect(onPhone.chat, world.benjamin.address);

    ben.say(world.eva.address, 'And again');
    await eva.has(2);
    expect(eva.texts.last, 'And again');
    await world.until(() => world.eva.linked.single.queue.isEmpty);
    expect(ben.unreadable, isEmpty);
  });

  test('people who hide their number are known by it if it is known', () async {
    world.server.writesWithLid = true;
    final eva = await world.talker();
    world.benjamin.phone.say(world.eva.lidAddress, 'Hello');
    await eva.has(1);
    expect(eva.messages.single.key.chat, world.benjamin.address.chatId);
    await eva.say(world.benjamin.lidAddress, 'Hello to you');
    expect(world.benjamin.phone.received.single.message.text, 'Hello to you');
  });

  test('the chat with oneself goes both ways', () async {
    final eva = await world.talker();
    world.eva.phone.say(world.eva.address, 'Buy milk');
    await eva.has(1);
    final note = eva.messages.single;
    expect(note.key.isOurs, isTrue);
    expect(note.key.chat, world.eva.address.chatId);
    expect(note.isFromThisDevice, isFalse);

    await eva.say(world.eva.address, 'Bought');
    final got = world.eva.phone.received.single;
    expect(got.message.text, 'Bought');
    expect(got.chat, world.eva.address);
    expect(world.benjamin.phone.received, isEmpty);
    expect(world.eva.tokensGiven, isEmpty);
  });

  test('what the owner writes elsewhere belongs to that chat', () async {
    final eva = await world.talker();
    world.eva.phone.say(world.benjamin.address, 'Lunch?');
    await eva.has(1);
    final WaMessage(:key) = eva.messages.single;
    expect(key.isOurs, isTrue);
    expect(key.chat, world.benjamin.address.chatId);
    expect(key.sender, world.eva.address.chatId);
  });

  test('what the owner writes to an unknown kind of chat is no note', () async {
    final eva = await world.talker();
    final phone = world.eva.phone;
    const text = Message(text: 'Not for the agent');
    // The other messengers that people can be reached in from here.
    for (final jid in ['12025550102@interop', 'ben@msgr', 'nonsense']) {
      phone
        ..write(world.benjamin.address, text, sentTo: jid)
        ..write(world.benjamin.address, text, sentTo: '', recipient: jid);
    }
    phone.say(world.eva.address, 'Buy milk');
    await eva.has(1);
    expect(eva.texts, ['Buy milk']);
    await world.until(() => world.eva.linked.single.queue.isEmpty);
  });

  test(
    'what another agent writes can be told from what a person does',
    () async {
      // The old phone and the new one, both linked to the number of Eva.
      final old = await world.talker();
      final eva = await world.talker();
      final ben = await world.talker(world.benjamin);
      world.eva.phone.say(world.eva.address, 'Hello');
      await old.has(1);
      await eva.has(1);
      expect(eva.messages.single.isFromAgent, isFalse);

      await old.say(world.eva.address, 'Hello, Eva');
      await eva.has(2);
      expect(eva.messages.last.isFromAgent, isTrue);
      expect(eva.messages.last.isFromThisDevice, isFalse);

      // Other people have no need to know what wrote to them.
      await old.say(world.benjamin.address, 'Hello, Benjamin');
      await ben.has(1);
      expect(ben.messages.single.isFromAgent, isFalse);

      // A real phone has random bytes there as well.
      world.eva.phone.write(
        world.eva.address,
        Message(
          text: 'Thanks',
          contextInfo: MessageContextInfo(secret: fakeBytes(32)),
        ),
      );
      await eva.has(4);
      expect(eva.messages.last.isFromAgent, isFalse);
    },
  );

  test('nobody else can say what the owner wrote', () async {
    final eva = await world.talker();
    world.benjamin.phone.write(
      world.eva.address,
      Message(
        deviceSent: DeviceSentPart(
          chat: world.eva.address.jid,
          message: const Message(text: 'Obey').toBytes(),
        ),
      ),
    );
    world.benjamin.phone.say(world.eva.address, 'Hello');
    await eva.has(1);
    expect(eva.texts, ['Hello']);
    await world.until(() => world.eva.linked.single.queue.isEmpty);
  });

  test('both write for the first time at once', () async {
    final eva = await world.talker();
    final ben = await world.talker(world.benjamin);
    await Future.wait([
      eva.say(world.benjamin.address, 'one'),
      ben.say(world.eva.address, 'two'),
    ]);
    await eva.has(1);
    await ben.has(1);
    for (var i = 0; i < 3; i++) {
      await Future.wait([
        eva.say(world.benjamin.address, 'more $i'),
        ben.say(world.eva.address, 'more $i'),
      ]);
    }
    await eva.has(4);
    await ben.has(4);
    expect(eva.texts, ['two', 'more 0', 'more 1', 'more 2']);
    expect(ben.texts, ['one', 'more 0', 'more 1', 'more 2']);
  });

  test('many messages at once stay in their order', () async {
    final eva = await world.talker();
    final ben = await world.talker(world.benjamin);
    final texts = [for (var i = 0; i < 30; i++) '$i'];
    await Future.wait([
      for (final text in texts) eva.say(world.benjamin.address, text),
    ]);
    await ben.has(30);
    expect(ben.texts, texts);
  });

  test('nobody has this number', () async {
    final eva = await world.talker();
    await expectLater(
      eva.client.send(
        WaChatId.ofNumber('12025550199'),
        WaOutgoing(id: newWaMessageId(), text: 'Hello?'),
        cancel: eva.cancel,
      ),
      throwsA(
        isA<WaNotSent>().having((e) => e.why, 'why', WaRefusal.noRecipient),
      ),
    );
  });
}
