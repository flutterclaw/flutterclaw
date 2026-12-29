import 'package:fc_whatsapp/src/api/messages.dart';
import 'package:fc_whatsapp/src/proto/message.dart';
import 'package:fc_whatsapp/src/proto/message_context.dart';
import 'package:fc_whatsapp/src/proto/message_parts.dart';
import 'package:fc_whatsapp/testing.dart';
import 'package:test/test.dart';

import '../support/world.dart';

void main() {
  late World world;
  late FakeWaAccount clara;
  late FakeGroup trip;
  setUp(() async {
    world = await World.start();
    clara = world.server.addAccount('12025550103', name: 'Clara');
    trip = world.server.addGroup('Trip', [world.eva, world.benjamin, clara]);
  });

  test('three people write in a group', () async {
    final eva = await world.talker();
    final ben = await world.talker(world.benjamin);

    clara.phone.say(trip.id, 'Who comes?');
    await eva.has(1);
    await ben.has(1);
    final got = eva.messages.single;
    expect(got.key.chat, trip.id.chatId);
    expect(got.key.sender, clara.address.chatId);
    expect(got.senderAliases, {clara.lidAddress.chatId});
    expect(got.chatTitle, 'Trip');

    await eva.say(trip.id, 'I do');
    await eva.say(trip.id, 'And bring food');
    await ben.has(3);
    expect(ben.texts, ['Who comes?', 'I do', 'And bring food']);
    expect(clara.phone.received.map((one) => one.message.content.text), [
      'I do',
      'And bring food',
    ]);
    expect(world.eva.phone.received, hasLength(3));
    expect(clara.phone.unreadable, isEmpty);
    await ben.say(trip.id, 'Me too');
    await eva.has(2);
    expect(eva.messages.last.senderName, 'Benjamin');
  });

  test('everybody gets the key once', () async {
    final eva = await world.talker();
    await eva.say(trip.id, 'one');
    await eva.say(trip.id, 'two');
    final sent = [
      for (final stanza in world.server.lastConnection.heard)
        if (stanza.tag == 'message') stanza,
    ];
    expect(sent.first.child('participants')!.children, hasLength(3));
    expect(sent.first.child('device-identity'), isNotNull);
    expect(sent.last.child('participants'), isNull);
    expect(sent.last['phash'], sent.first['phash']);
    expect(sent.last['addressing_mode'], 'lid');
    // One question about the group, one about the devices, one for the keys.
    final asked = world.server.lastConnection.heard.where(
      (stanza) => stanza['type'] == 'get' && stanza['xmlns'] != 'encrypt',
    );
    expect(asked.map((stanza) => stanza['xmlns']), ['w:g2', 'usync']);
  });

  test('a server that always knows better is asked once', () async {
    final eva = await world.talker();
    int asked() => world.server.lastConnection.heard
        .where((one) => one['xmlns'] == 'w:g2')
        .length;
    world.server.hash = '2:AAAAAAAA';
    for (final text in ['one', 'two', 'three', 'four']) {
      await eva.say(trip.id, text);
    }
    expect(asked(), 2);
    // Something else changed.
    world.server.hash = '2:BBBBBBBB';
    await eva.say(trip.id, 'five');
    await eva.say(trip.id, 'six');
    await eva.say(trip.id, 'seven');
    expect(asked(), 3);
    // Both agreed in between, so it is news again.
    world.server.hash = null;
    await eva.say(trip.id, 'eight');
    world.server.hash = '2:BBBBBBBB';
    await eva.say(trip.id, 'nine');
    await eva.say(trip.id, 'ten');
    expect(asked(), 4);
  });

  test('whoever left cannot read on', () async {
    final eva = await world.talker();
    await eva.say(trip.id, 'Clara is here');
    world.server.leave(trip, clara);
    await world.until(() => world.eva.linked.single.queue.isEmpty);
    await eva.say(trip.id, 'Clara is gone');
    final last = world.server.lastConnection.heard.lastWhere(
      (stanza) => stanza.tag == 'message',
    );
    final to = last.child('participants')!.children.map((one) => one['jid']);
    expect(to, {world.benjamin.lidAddress.jid, world.eva.lidAddress.jid});
    expect(clara.phone.received, hasLength(1));
    expect(
      world.benjamin.phone.received.last.message.content.text,
      'Clara is gone',
    );
  });

  test('a new member can read what comes after', () async {
    final dora = world.server.addAccount('12025550104', name: 'Dora');
    final eva = await world.talker();
    await eva.say(trip.id, 'Without Dora');
    // The server sees by the hash that Eva does not know of her.
    trip.members.add(dora);
    await eva.say(trip.id, 'Hello Dora');
    await eva.say(trip.id, 'Welcome');
    expect(dora.phone.received.last.message.content.text, 'Welcome');
  });

  test('a mention and a reply in a group are understood', () async {
    final eva = await world.talker();
    await eva.say(trip.id, 'Shall we go?', id: 'THEFIRST');
    clara.phone.write(
      trip.id,
      Message(
        extendedText: ExtendedText(
          text: 'Yes @${world.eva.lid}',
          context: ContextInfo(
            quotedId: 'THEFIRST',
            quotedSender: world.eva.lidAddress.jid,
            quotedMessage: const Message(text: 'Shall we go?').toBytes(),
            mentions: [world.eva.lidAddress.jid],
          ),
        ),
      ),
    );
    await eva.has(1);
    final got = eva.messages.single;
    expect(got.mentions, {
      world.eva.address.chatId,
      world.eva.lidAddress.chatId,
    });
    expect(got.quoted!.text, 'Shall we go?');
    expect(got.quoted!.isFromThisDevice, isTrue);
    expect(got.quoted!.key.isOurs, isTrue);

    // And the other way round.
    await eva.send(
      trip.id,
      WaOutgoing(
        id: newWaMessageId(),
        text: 'Great @${clara.number}',
        quoted: WaQuoted(key: got.key),
        mentions: {clara.address.chatId},
      ),
    );
    final reply = clara.phone.received.last.message.content.extendedText!;
    expect(reply.text, 'Great @${clara.lid}');
    expect(reply.context!.mentions, [clara.lidAddress.jid]);
    expect(reply.context!.quotedSender, clara.lidAddress.jid);
    final quote = Message.fromBytes(reply.context!.quotedMessage!);
    expect(quote.extendedText!.text, 'Yes @${world.eva.lid}');
    expect(quote.context, isNull);
  });

  test('a group that knows people by their number', () async {
    trip.usesLid = false;
    final eva = await world.talker();
    clara.phone.say(trip.id, 'Hello');
    await eva.has(1);
    expect(eva.messages.single.key.sender, clara.address.chatId);
    await eva.say(trip.id, 'Hello all');
    expect(clara.phone.received.single.message.content.text, 'Hello all');
  });

  test('the list of groups', () async {
    final eva = await world.talker();
    world.server.addGroup('Without Eva', [world.benjamin, clara]);
    final groups = await eva.client.groups(eva.cancel);
    expect(groups.single.title, 'Trip');
    expect(groups.single.size, 3);
    expect(groups.single.id, trip.id.chatId);
  });

  test('a group this account is not in', () async {
    final other = world.server.addGroup('Others', [world.benjamin, clara]);
    final eva = await world.talker();
    await expectLater(
      eva.say(other.id, 'Hello?'),
      throwsA(isA<WaNotSent>().having((e) => e.code, 'code', 403)),
    );
  });
}
