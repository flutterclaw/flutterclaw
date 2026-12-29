import 'dart:typed_data';

import 'package:fc_whatsapp/src/connection/stanzas.dart';
import 'package:fc_whatsapp/src/proto/message.dart';
import 'package:fc_whatsapp/src/signal/key_agreement.dart';
import 'package:fc_whatsapp/src/signal/signal_groups.dart';
import 'package:fc_whatsapp/src/signal/signal_sessions.dart';
import 'package:fc_whatsapp/src/wire/address.dart';
import 'package:fc_whatsapp/src/wire/node.dart';
import 'package:test/test.dart';

import '../support/world.dart';

/// The server brings what one device encrypts to another, which is what the tests of
/// messages are built on.
void main() {
  test('a phone writes to a linked device, which can read it', () async {
    final world = await World.start();
    final phone = await world.linkedPhone();
    final running = await phone.online();

    world.benjamin.phone.say(world.eva.address, 'Hello Eva');
    world.eva.phone.say(world.benjamin.address, 'Hello Benjamin');
    await world.until(() => _messagesOf(phone).length == 2);

    final [fromBenjamin, fromEva] = _messagesOf(phone);
    expect(fromBenjamin['notify'], 'Benjamin');
    expect(_read(phone, fromBenjamin).text, 'Hello Eva');
    expect(fromEva['recipient'], world.benjamin.address.jid);
    final sent = _read(phone, fromEva).deviceSent!;
    expect(Message.fromBytes(sent.message!).text, 'Hello Benjamin');

    // And the phones among themselves.
    expect(world.eva.phone.received.single.message.text, 'Hello Eva');
    expect(world.benjamin.phone.received.single.message.text, 'Hello Benjamin');
    expect(world.eva.linked.single.queue, isEmpty);
    await running.stop();
  });

  test('a message for a group reaches everybody in it', () async {
    final world = await World.start();
    final group = world.server.addGroup('Trip', [world.eva, world.benjamin]);
    final phone = await world.linkedPhone();
    final running = await phone.online();

    world.benjamin.phone
      ..say(group.id, 'one')
      ..say(group.id, 'two');
    await world.until(() => _messagesOf(phone).length == 2);

    final [first, second] = _messagesOf(phone);
    expect(second.childrenNamed('enc').map((enc) => enc['type']), ['skmsg']);
    final key = _read(phone, first).groupKey!;
    final groups = SignalGroups(phone.db)
      ..receiveKey(group.id, first.address('participant')!, key.distribution!);
    final texts = [
      for (final stanza in [first, second])
        _unpadded(
          groups.decrypt(
            group.id,
            stanza.address('participant')!,
            stanza.childrenNamed('enc').last.bytes!,
          ),
        ).text,
    ];
    expect(texts, ['one', 'two']);
    expect(world.eva.phone.received.map((m) => m.message.text), texts);
    await running.stop();
  });

  test('two linked devices write to each other', () async {
    final world = await World.start();
    final eva = await world.linkedPhone();
    final benjamin = await world.linkedPhone(world.benjamin);
    final running = [await eva.online(), await benjamin.online()];
    final to = world.benjamin.linked.single.address;
    final connection = eva.conversation.connection!;

    final devices = await connection.ask(
      WaNode(
        'iq',
        attributes: const {'to': waServer, 'type': 'get', 'xmlns': 'usync'},
        children: [
          WaNode(
            'usync',
            children: [
              const WaNode('query', children: [WaNode('devices')]),
              WaNode(
                'list',
                children: [
                  WaNode('user', attributes: {'jid': to.bare.jid}),
                ],
              ),
            ],
          ),
        ],
      ),
    );
    final list = devices
        .child('usync')!
        .child('list')!
        .child('user')!
        .child('devices')!
        .child('device-list')!;
    expect(list.childrenNamed('device').map((d) => d['id']), ['0', '1']);

    final keys = await connection.ask(
      WaNode(
        'iq',
        attributes: const {'to': waServer, 'type': 'get', 'xmlns': 'encrypt'},
        children: [
          WaNode(
            'key',
            children: [
              WaNode('user', attributes: {'jid': to.jid}),
            ],
          ),
        ],
      ),
    );
    final sessions = _sessionsOf(eva)
      ..begin(to, _bundle(keys.child('list')!.child('user')!));
    expect(world.benjamin.linked.single.keys, hasLength(811));

    final encrypted = sessions.encrypt(
      to,
      Uint8List.fromList([...const Message(text: 'Hi').toBytes(), 1]),
    );
    final taken = await connection.ask(
      WaNode(
        'message',
        attributes: {'id': 'M1', 'to': to.bare.jid, 'type': 'text'},
        children: [
          WaNode(
            'participants',
            children: [
              WaNode(
                'to',
                attributes: {'jid': to.jid},
                children: [
                  WaNode.bytes(
                    'enc',
                    encrypted.bytes,
                    attributes: {'v': '2', 'type': encrypted.type},
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
    expect(taken['error'], isNull);
    await world.until(() => _messagesOf(benjamin).isNotEmpty);
    final message = _messagesOf(benjamin).single;
    expect(message.address('from'), world.eva.linked.single.address);
    expect(_read(benjamin, message).text, 'Hi');
    for (final one in running) {
      await one.stop();
    }
  });
}

List<WaNode> _messagesOf(ThisPhone phone) => [
  for (final stanza in phone.conversation.handled)
    if (stanza.tag == 'message') stanza,
];

SignalSessions _sessionsOf(ThisPhone phone) {
  final link = phone.db.link.read()!;
  return SignalSessions(
    phone.db,
    identity: link.identity,
    registrationId: link.registrationId,
  );
}

/// The first part of [stanza], which is for this device alone.
Message _read(ThisPhone phone, WaNode stanza) {
  final part = stanza.childrenNamed('enc').first;
  return _unpadded(
    _sessionsOf(phone).decrypt(
      (stanza.address('participant') ?? stanza.address('from'))!,
      part.bytes!,
      isPreKey: part['type'] == 'pkmsg',
    ),
  );
}

Message _unpadded(Uint8List padded) =>
    Message.fromBytes(padded.sublist(0, padded.length - padded.last));

PreKeyBundle _bundle(WaNode user) {
  final signed = user.child('skey')!;
  final key = user.child('key')!;
  return PreKeyBundle(
    registrationId: readBigEndian(user.child('registration')!.bytes)!,
    identityKey: user.child('identity')!.bytes!,
    signedPreKeyId: readBigEndian(signed.child('id')!.bytes)!,
    signedPreKey: signed.child('value')!.bytes!,
    signature: signed.child('signature')!.bytes!,
    preKeyId: readBigEndian(key.child('id')!.bytes),
    preKey: key.child('value')!.bytes,
  );
}
