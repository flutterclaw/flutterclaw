import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:fc_whatsapp/src/proto/message.dart';
import 'package:fc_whatsapp/src/proto/message_context.dart';
import 'package:fc_whatsapp/src/proto/message_control.dart';
import 'package:fc_whatsapp/src/proto/message_media.dart';
import 'package:fc_whatsapp/src/proto/message_parts.dart';
import 'package:fc_whatsapp/src/proto/message_plan_parts.dart';
import 'package:fc_whatsapp/src/proto/message_quote.dart';
import 'package:fc_whatsapp/src/proto/proto_writer.dart';
import 'package:test/test.dart';

import 'proto_vectors.dart';

final _b = patternBytes;

const _key = MessageKey(
  chat: '34600000001@s.whatsapp.net',
  isFromMe: false,
  id: '3EB0AA',
  sender: '100000000000001@lid',
);

final _context = ContextInfo(
  quotedId: '3EB0BB',
  quotedSender: '100000000000001@lid',
  quotedMessage: const Message(text: '¿Vienes?').toBytes(),
  quotedChat: 'status@broadcast',
  mentions: const ['34600000001@s.whatsapp.net', '100000000000002@lid'],
  forwardingScore: 3,
  isForwarded: true,
  expiration: 604800,
  expirationSetAt: 1767000000,
  mentionsEverybody: true,
);

MediaMessage _file(
  MediaKind kind, {
  String? mimeType,
  String? caption,
  String? title,
  String? name,
  int? pages,
  int? seconds,
  bool? isVoice,
  bool? isGif,
  bool? isAnimated,
  int? height,
  int? width,
  Uint8List? thumbnail,
  Uint8List? waveform,
  bool? isViewOnce,
  bool hasContext = true,
}) => MediaMessage(
  kind: kind,
  url: 'https://mmg.whatsapp.net/v/x',
  mimeType: mimeType,
  caption: caption,
  title: title,
  name: name,
  hash: _b(32),
  size: 123456789012,
  pages: pages,
  seconds: seconds,
  isVoice: isVoice,
  isGif: isGif,
  isAnimated: isAnimated,
  height: height,
  width: width,
  key: _b(32, 3),
  encryptedHash: _b(32, 5),
  path: '/v/x?a=b',
  keyTimestamp: 1767000000,
  thumbnail: thumbnail,
  waveform: waveform,
  isViewOnce: isViewOnce,
  context: hasContext ? _context : null,
);

final Map<String, Message> _messages = {
  'text': const Message(text: 'Año 😀'),
  'answer': Message(
    extendedText: ExtendedText(
      text: 'Mira https://example.org',
      link: 'https://example.org',
      linkTitle: 'Example',
      linkDescription: 'A page',
      context: _context,
    ),
    contextInfo: MessageContextInfo(
      devices: DeviceListMetadata(
        senderKeyHash: _b(10),
        senderTimestamp: 1767000000,
        senderKeyIndexes: const [0, 1, 300],
        recipientKeyHash: _b(10, 3),
        recipientTimestamp: 1767000001,
        recipientKeyIndexes: const [2],
      ),
      devicesVersion: 2,
      secret: _b(32),
      padding: _b(5),
      reportingTokenVersion: 1,
    ),
  ),
  'image': Message(
    media: _file(
      MediaKind.image,
      mimeType: 'image/jpeg',
      caption: 'A cat',
      height: 768,
      width: 1024,
      thumbnail: _b(30),
      isViewOnce: true,
    ),
  ),
  'document': Message(
    media: _file(
      MediaKind.document,
      mimeType: 'application/pdf',
      title: 'Bill',
      name: 'bill.pdf',
      pages: 3,
      caption: 'See page 2',
      thumbnail: _b(30),
    ),
  ),
  'audio': Message(
    media: _file(
      MediaKind.audio,
      mimeType: 'audio/ogg; codecs=opus',
      seconds: 7,
      isVoice: true,
      waveform: _b(64),
      isViewOnce: false,
      caption: 'Listen',
    ),
  ),
  'video': Message(
    media: _file(
      MediaKind.video,
      mimeType: 'video/mp4',
      seconds: 70,
      caption: 'A dog',
      isGif: true,
      height: 360,
      width: 640,
      thumbnail: _b(30),
      isViewOnce: false,
    ),
  ),
  'sticker': Message(
    media: _file(
      MediaKind.sticker,
      mimeType: 'image/webp',
      height: 512,
      width: 512,
      isAnimated: true,
      thumbnail: _b(30),
    ),
  ),
  'location': Message(
    location: LocationPart(
      latitude: 41.387,
      longitude: 2.17,
      name: 'Café',
      address: 'Street 1',
      url: 'https://example.org',
      caption: 'Here',
      context: _context,
    ),
  ),
  'liveLocation': Message(
    location: LocationPart(
      latitude: -41.5,
      longitude: -2.17,
      caption: 'On my way',
      isLive: true,
      context: _context,
    ),
  ),
  'contact': Message(
    contact: ContactPart(
      name: 'Ana',
      vcard: 'BEGIN:VCARD\nEND:VCARD',
      context: _context,
    ),
  ),
  'contacts': Message(
    contacts: ContactList(
      name: '2 contacts',
      contacts: const [
        ContactPart(name: 'Ana', vcard: 'x'),
        ContactPart(name: 'Eva', vcard: 'y'),
      ],
      context: _context,
    ),
  ),
  'reaction': const Message(
    reaction: ReactionPart(key: _key, emoji: '👀', sentAt: 1767000000123),
  ),
  'poll': Message(
    poll: PollPart(
      question: 'Where?',
      options: const ['Here', 'There'],
      selectable: 1,
      context: _context,
    ),
  ),
  'invite': Message(
    invite: GroupInvitePart(
      group: '120363000000000001@g.us',
      code: 'abc',
      expiresAt: 1767000000,
      groupName: 'Family',
      caption: 'Join',
      context: _context,
    ),
  ),
  'event': Message(
    event: EventPart(
      name: 'Dinner',
      description: 'At nine',
      location: const LocationPart(latitude: 1.5, longitude: 2.5, name: 'Home'),
      joinLink: 'https://example.org',
      startsAt: 1767000000,
      endsAt: 1767003600,
      isCanceled: false,
      context: _context,
    ),
  ),
  'revoke': const Message(
    protocol: ProtocolPart(kind: ProtocolKind.revoke, key: _key),
  ),
  'edit': Message(
    protocol: ProtocolPart(
      kind: ProtocolKind.edit,
      key: _key,
      editedMessage: const Message(text: 'Better').toBytes(),
      at: 1767000000123,
    ),
  ),
  'protocol': Message(
    protocol: ProtocolPart(
      kind: ProtocolKind.lidMapping,
      expiration: 86400,
      expirationSetAt: 1767000000,
      lidMapping: _b(9),
    ),
  ),
  'groupKey': Message(
    groupKey: GroupKeyPart(
      group: '120363000000000001@g.us',
      distribution: _b(70),
    ),
    contextInfo: MessageContextInfo(secret: _b(32)),
  ),
  'deviceSent': Message(
    deviceSent: DeviceSentPart(
      chat: '34600000001@s.whatsapp.net',
      message: const Message(text: 'To another').toBytes(),
      participantsHash: '2:abc',
    ),
    contextInfo: MessageContextInfo(secret: _b(32)),
  ),
  'wrapped': Message(
    wrapper: MessageWrapper.ephemeral,
    wrapped: Message(
      wrapper: MessageWrapper.viewOnceV2,
      wrapped: Message(
        media: _file(MediaKind.image, caption: 'Once', hasContext: false),
      ),
    ),
  ),
};

/// Writes the parts that were read, and not the bytes they came from.
Message _rebuilt(Message read) => Message(
  text: read.text,
  extendedText: read.extendedText,
  media: read.media,
  location: read.location,
  contact: read.contact,
  contacts: read.contacts,
  reaction: read.reaction,
  poll: read.poll,
  invite: read.invite,
  event: read.event,
  protocol: read.protocol,
  deviceSent: read.deviceSent,
  groupKey: read.groupKey,
  contextInfo: read.contextInfo,
  wrapper: read.wrapper,
  wrapped: read.wrapped == null ? null : _rebuilt(read.wrapped!),
);

void main() {
  group('like the reference:', () {
    _messages.forEach((name, message) {
      test(name, () {
        final expected = protoVector(name);
        expect(message.toBytes(), expected);
        final read = Message.fromBytes(expected);
        expect(read.otherFields, isEmpty);
        expect(read.toBytes(), expected);
        expect(_rebuilt(read).toBytes(), expected);
      });
    });
  });

  test('finds what surrounds each kind of content', () {
    for (final name in [
      ...['answer', 'image', 'document', 'audio', 'video', 'sticker'],
      ...['location', 'liveLocation', 'contact', 'contacts', 'poll'],
      ...['invite', 'event'],
    ]) {
      final context = Message.fromBytes(protoVector(name)).context;
      expect(context?.quotedId, '3EB0BB', reason: name);
    }
  });

  test('reads all kinds of polls and of pressed buttons', () {
    Message read(String name) =>
        Message.fromBytes(protoVector(name, group: 'onlyRead'));
    for (final version in ['2', '3', '5']) {
      final poll = read('pollCreationMessageV$version').poll;
      expect((poll?.question, poll?.options.single), ('Where?', 'Here'));
    }
    for (final kind in ['buttons', 'template', 'list', 'interactive']) {
      expect(read(kind).choice, 'Yes', reason: kind);
    }
    expect(read('ptv').media?.kind, MediaKind.video);
    expect(read('ptv').media?.seconds, 3);
  });

  test('names the parts it does not understand', () {
    Message read(String name) =>
        Message.fromBytes(protoVector(name, group: 'onlyRead'));
    expect(read('pollVote').otherFields, {MessageField.pollVote});
    expect(read('album').otherFields, {MessageField.album});
  });

  test('takes off whatever lies around a message', () {
    final names = protoVectors['wrappers']! as Map<String, Object?>;
    expect(names, hasLength(MessageWrapper.values.length));
    final seen = <MessageWrapper>{};
    for (final name in names.keys) {
      final message = Message.fromBytes(protoVector(name, group: 'wrappers'));
      expect(message.text, isNull);
      expect(message.content.text, 'inside', reason: name);
      seen.add(message.wrappers.single);
    }
    expect(seen, hasLength(MessageWrapper.values.length));
    final twice = Message.fromBytes(protoVector('wrapped'));
    expect(twice.wrappers, [
      MessageWrapper.ephemeral,
      MessageWrapper.viewOnceV2,
    ]);
    expect(twice.content.media?.caption, 'Once');
  });

  group('quotes the content alone:', () {
    final quotes = protoVectors['quotes']! as Map<String, Object?>;
    for (final MapEntry(key: name, :value) in quotes.entries) {
      test(name, () {
        final {'message': message, 'quote': quote} = (value! as Map)
            .cast<String, String>();
        expect(
          quoteOf(Message.fromBytes(base64Decode(message))),
          base64Decode(quote),
        );
      });
    }

    test('nothing', () => expect(quoteOf(const Message()), isEmpty));
  });

  test('keeps a message that has parts nobody knows', () {
    final bytes =
        (ProtoWriter()
              ..text(1, 'Hi')
              ..bytes(5000, _b(9)))
            .toBytes();
    final message = Message.fromBytes(bytes);
    expect(message.text, 'Hi');
    expect(message.otherFields, {5000});
    expect(message.toBytes(), bytes);
  });

  test(
    'does not take a protocol message without a kind for one that revokes',
    () {
      final message = Message(protocol: const ProtocolPart(key: _key))
          .toBytes();
      expect(Message.fromBytes(message).protocol?.kind, isNull);
    },
  );

  test('counts only so many mentions, contacts and options', () {
    final message = Message.fromBytes(
      Message(
        contacts: ContactList(
          contacts: List.filled(1000, const ContactPart()),
          context: ContextInfo(mentions: List.filled(5000, '1@lid')),
        ),
        poll: PollPart(options: List.filled(1000, 'x')),
      ).toBytes(),
    );
    expect(message.contacts?.contacts, hasLength(ContactList.maxContacts));
    expect(
      message.contacts?.context?.mentions,
      hasLength(ContextInfo.maxMentions),
    );
    expect(message.poll?.options, hasLength(PollPart.maxOptions));
  });

  test('refuses messages that lie in each other without an end', () {
    var message = const Message(text: 'x');
    for (var i = 0; i < 100; i++) {
      message = Message(wrapper: MessageWrapper.ephemeral, wrapped: message);
    }
    final bytes = message.toBytes();
    expect(() => Message.fromBytes(bytes), throwsFormatException);
  });

  test('ends on damaged messages', () {
    final random = Random(1);
    final names = (protoVectors['messages']! as Map<String, Object?>).keys
        .toList();
    for (var i = 0; i < 5000; i++) {
      final bytes = protoVector(names[random.nextInt(names.length)]);
      for (var n = random.nextInt(4); n >= 0; n--) {
        bytes[random.nextInt(bytes.length)] = random.nextInt(256);
      }
      try {
        final message = Message.fromBytes(bytes);
        quoteOf(message);
      } on FormatException {
        // One of the two right ways to end.
      }
    }
  });
}
