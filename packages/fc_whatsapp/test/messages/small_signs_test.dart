import 'package:fc_whatsapp/src/api/closed.dart';
import 'package:fc_whatsapp/src/api/messages.dart';
import 'package:fc_whatsapp/src/proto/message.dart';
import 'package:fc_whatsapp/src/proto/message_context.dart';
import 'package:fc_whatsapp/src/proto/message_control.dart';
import 'package:fc_whatsapp/src/proto/message_parts.dart';
import 'package:fc_whatsapp/src/wire/address.dart';
import 'package:fc_whatsapp/src/wire/node.dart';
import 'package:test/test.dart';

import '../support/world.dart';

/// Receipts, reactions and what shows that somebody writes.
void main() {
  late World world;
  late Running eva;
  setUp(() async {
    world = await World.start();
    eva = await world.talker();
  });

  List<WaNode> heard(String tag, [String? type]) => [
    for (final stanza in world.eva.linked.single.connection!.heard)
      if (stanza.tag == tag && (type == null || stanza['type'] == type)) stanza,
  ];

  test(
    'what arrives is confirmed without saying that somebody looks',
    () async {
      final id = world.benjamin.phone.say(world.eva.address, 'one');
      final own = world.eva.phone.say(world.benjamin.address, 'two');
      await world.until(() => heard('receipt').length == 2);
      final [first, second] = heard('receipt');
      expect(first.attributes, {
        'id': id,
        'to': world.benjamin.address.jid,
        'type': 'inactive',
      });
      expect(second.attributes, {
        'id': own,
        'to': world.eva.address.jid,
        'recipient': world.benjamin.address.jid,
        'type': 'sender',
      });
    },
  );

  test(
    'people see the name of the owner, and never that they are there',
    () async {
      await world.until(() => heard('presence').isNotEmpty);
      expect(heard('presence').single.attributes, {'type': 'unavailable'});

      world.eva.phone.say(world.benjamin.address, 'one');
      await world.until(() => heard('presence').length == 2);
      const named = {'type': 'unavailable', 'name': 'Eva'};
      expect(heard('presence').last.attributes, named);

      // Once is enough, and the next connection knows it from the beginning.
      world.eva.phone.say(world.benjamin.address, 'two');
      world.benjamin.phone.say(world.eva.address, 'three');
      await eva.has(3);
      expect(heard('presence'), hasLength(2));
      await eva.stop();
      await eva.phone.online();
      await world.until(() => heard('presence').isNotEmpty);
      expect(heard('presence').single.attributes, named);
    },
  );

  test('the past of the account is confirmed twice', () async {
    final id = world.eva.phone.write(
      world.eva.address,
      const Message(protocol: ProtocolPart(kind: ProtocolKind.historySync)),
    );
    await world.until(() => heard('receipt').length == 2);
    expect(heard('receipt').map((one) => (one['id'], one['type'])), [
      (id, 'sender'),
      (id, 'hist_sync'),
    ]);
  });

  test('an emoji on a message of this device is told, and no other', () async {
    Future<void> react(String id, String emoji) async =>
        world.benjamin.phone.write(
          world.eva.address,
          Message(
            reaction: ReactionPart(
              key: MessageKey(
                chat: world.eva.address.jid,
                isFromMe: false,
                id: id,
              ),
              emoji: emoji,
            ),
          ),
        );
    final own = world.benjamin.phone.say(world.eva.address, 'one');
    await eva.has(1);
    final sent = await eva.say(world.benjamin.address, 'Shall I?');
    await react(own, '👍');
    await react(sent.key.id, '');
    await react(sent.key.id, '👍');
    world.benjamin.phone.say(world.eva.address, 'two');
    await eva.has(3);
    final WaMessage(:reaction, :text, :key) = eva.messages[1];
    expect(reaction?.emoji, '👍');
    expect(reaction?.messageId, sent.key.id);
    expect(text, isEmpty);
    expect(key.isOurs, isFalse);
    expect(eva.messages.last.reaction, isNull);
  });

  test('what was read is said in one receipt for each person', () async {
    world.server.writesWithLid = true;
    final trip = world.server.addGroup('Trip', [world.eva, world.benjamin]);
    final ids = [
      for (var i = 0; i < 3; i++)
        world.benjamin.phone.say(world.eva.lidAddress, '$i'),
    ];
    final inGroup = world.benjamin.phone.say(trip.id, 'all');
    await eva.has(4);
    await eva.client.markRead([for (final one in eva.messages) one.key]);
    await world.until(() => heard('receipt', 'read').length == 2);
    final read = heard('receipt', 'read');
    // Which chat comes first is nobody's promise.
    final direct = read.singleWhere((one) => one['participant'] == null);
    final group = read.singleWhere((one) => one['participant'] != null);
    expect(direct['id'], ids.first);
    // In the form in which the messages came.
    expect(direct['to'], world.benjamin.lidAddress.jid);
    expect(
      direct.child('list')!.children.map((item) => item['id']),
      ids.skip(1),
    );
    expect(group['id'], inGroup);
    expect(group['to'], trip.id.jid);
    expect(group['participant'], world.benjamin.lidAddress.jid);
    await world.until(
      () => world.benjamin.phone.receipts.any((one) => one['type'] == 'read'),
    );
  });

  test('nobody is told when the owner does not want it', () async {
    world.eva.tellsRead = false;
    world.benjamin.phone.say(world.eva.address, 'one');
    await eva.has(1);
    await eva.client.markRead([eva.messages.single.key]);
    await world.until(() => heard('receipt', 'read-self').isNotEmpty);
    expect(heard('receipt', 'read'), isEmpty);
  });

  test('a reaction', () async {
    world.benjamin.phone.say(world.eva.address, 'one');
    await eva.has(1);
    final key = eva.messages.single.key;
    await eva.client.react(key, '👍', cancel: eva.cancel);
    final got = world.benjamin.phone.received.single.message.reaction!;
    expect(got.emoji, '👍');
    expect(got.key!.id, key.id);
    expect(got.key!.isFromMe, isFalse);
    final enc = heard(
      'message',
      'reaction',
    ).single.child('participants')!.children.first.child('enc')!;
    expect(enc['decrypt-fail'], 'hide');
    await eva.client.react(key, '', cancel: eva.cancel);
    expect(world.benjamin.phone.received.last.message.reaction!.emoji, '');
    expect(heard('message', 'reaction').map((one) => one['edit']), [null, '7']);
  });

  test('a message of ours is corrected and taken back', () async {
    final sent = await eva.say(world.benjamin.address, 'one');
    final chat = world.benjamin.address.chatId;
    await eva.client.edit(chat, sent.key.id, 'two', cancel: eva.cancel);
    await eva.client.revoke(chat, sent.key.id, cancel: eva.cancel);
    final [edit, revoke] = [
      for (final one in world.benjamin.phone.received.skip(1))
        one.message.protocol!,
    ];
    expect(edit.kind, ProtocolKind.edit);
    expect(edit.key!.id, sent.key.id);
    expect(edit.key!.isFromMe, isTrue);
    expect(edit.key!.chat, world.benjamin.address.jid);
    expect(Message.fromBytes(edit.editedMessage!).text, 'two');
    expect(revoke.kind, ProtocolKind.revoke);
    expect(revoke.key!.id, sent.key.id);
    expect(revoke.key!.isFromMe, isTrue);
    expect(heard('message').map((one) => (one['type'], one['edit'])), [
      ('text', null),
      ('text', '1'),
      ('text', '7'),
    ]);
    expect(
      heard('message').map(
        (one) => one
            .child('participants')!
            .children
            .first
            .child('enc')!['decrypt-fail'],
      ),
      [null, 'hide', 'hide'],
      reason: 'nobody waits for a change that cannot be read',
    );
  });

  test('a reaction that is told has no words', () async {
    final ben = await world.talker(world.benjamin);
    await eva.say(world.benjamin.address, 'one');
    await ben.has(1);
    await ben.client.react(ben.messages.single.key, '👍', cancel: ben.cancel);
    await ben.say(world.eva.address, 'two');
    await eva.has(2);
    expect(eva.texts, ['', 'two']);
    expect(eva.messages.first.reaction?.emoji, '👍');
  });

  test('writing and recording show', () async {
    final chat = world.benjamin.address.chatId;
    await eva.client.showTyping(chat);
    await eva.client.showTyping(chat, isRecording: true);
    await world.until(() => heard('chatstate').length == 2);
    final [writing, recording] = heard('chatstate');
    expect(writing['to'], world.benjamin.address.jid);
    expect(writing['from'], world.eva.linked.single.address.jid);
    expect(writing.child('composing')!['media'], isNull);
    expect(recording.child('composing')!['media'], 'audio');
  });

  test('without a connection there is nothing of it', () async {
    await eva.stop();
    final chat = world.benjamin.address.chatId;
    final lost = throwsA(
      isA<WaClosed>().having((closed) => closed.end, 'end', WaEnd.lost),
    );
    await expectLater(eva.client.showTyping(chat), lost);
    await expectLater(eva.client.markRead(const []), lost);
    await expectLater(eva.client.groups(eva.cancel), lost);
  });

  test('status updates, channels and calls are only confirmed', () async {
    final device = world.eva.linked.single;
    WaNode message(String from) => WaNode(
      'message',
      attributes: {
        'id': from,
        'from': from,
        'participant': world.benjamin.address.jid,
        't': '1798762000',
        'type': 'text',
      },
      children: const [
        WaNode('enc', attributes: {'type': 'msg'}),
      ],
    );
    world.server
      ..deliver(device, message(WaAddress.status.jid))
      ..deliver(device, message('123@broadcast'))
      ..deliver(device, message('123@newsletter'))
      ..deliver(device, message('13135550002@s.whatsapp.net'))
      ..deliver(
        device,
        WaNode(
          'call',
          attributes: {'id': 'call', 'from': world.benjamin.address.jid},
          children: const [WaNode('offer')],
        ),
      );
    await world.until(() => device.queue.isEmpty);
    expect(eva.messages, isEmpty);
    expect(heard('receipt'), isEmpty);
    expect(heard('ack').map((ack) => ack['class']).toSet(), {
      'message',
      'call',
    });
  });
}
