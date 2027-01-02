import 'dart:typed_data';

import 'package:meta/meta.dart';

import 'message_association.dart';
import 'message_context.dart';
import 'message_control.dart';
import 'message_media.dart';
import 'message_parts.dart';
import 'message_plan_parts.dart';
import 'proto_reader.dart';
import 'proto_writer.dart';

/// What can lie around a message, by its number in a [Message].
enum MessageWrapper {
  viewOnce(37),
  ephemeral(40),
  documentWithCaption(53),
  viewOnceV2(55),
  edited(58),
  viewOnceV2Extension(59),
  groupMentioned(62),
  botInvoke(67),
  lottieSticker(74),
  pollOptionImage(90),
  associatedChild(91),
  pollV4(93),
  groupStatus(96),
  botTask(100),
  question(101),
  groupStatusV2(103),
  spoiler(118),
  audioSticker(134);

  const MessageWrapper(this.field);

  final int field;
}

/// Numbers in [Message.otherFields] that are not something somebody said.
abstract final class MessageField {
  static const call = 10;
  static const pollVote = 50;
  static const keepInChat = 51;
  static const encryptedReaction = 56;
  static const pinInChat = 63;
  static const callLog = 69;
  static const encryptedComment = 71;
  static const encryptedEventAnswer = 76;

  /// The message is only on the phone of the owner.
  static const placeholder = 80;
  static const secretEncrypted = 82;

  /// Says how many pictures follow.
  static const album = 83;
}

/// The content of a message after decryption, or before encryption.
///
/// It holds the parts this app understands. What was read keeps its bytes, so
/// that it goes on as it came: [toBytes] of a message that was read gives
/// exactly what was read.
@immutable
final class Message {
  const Message({
    this.text,
    this.extendedText,
    this.media,
    this.location,
    this.contact,
    this.contacts,
    this.reaction,
    this.poll,
    this.invite,
    this.event,
    this.choice,
    this.protocol,
    this.deviceSent,
    this.groupKey,
    this.contextInfo,
    this.wrapper,
    this.wrapped,
  }) : assert((wrapper == null) == (wrapped == null), 'both or none'),
       otherFields = const {},
       _source = null;

  const Message._({
    required this.text,
    required this.extendedText,
    required this.media,
    required this.location,
    required this.contact,
    required this.contacts,
    required this.reaction,
    required this.poll,
    required this.invite,
    required this.event,
    required this.choice,
    required this.protocol,
    required this.deviceSent,
    required this.groupKey,
    required this.contextInfo,
    required this.wrapper,
    required this.wrapped,
    required this.otherFields,
    required Uint8List this._source,
  });

  factory Message.fromBytes(Uint8List bytes) =>
      Message.read(ProtoReader(bytes));

  factory Message.read(ProtoReader reader) {
    String? text;
    ExtendedText? extendedText;
    MediaMessage? media;
    LocationPart? location;
    ContactPart? contact;
    ContactList? contacts;
    ReactionPart? reaction;
    PollPart? poll;
    GroupInvitePart? invite;
    EventPart? event;
    String? choice;
    ProtocolPart? protocol;
    DeviceSentPart? deviceSent;
    GroupKeyPart? groupKey;
    MessageContextInfo? contextInfo;
    MessageWrapper? wrapper;
    Message? wrapped;
    final otherFields = <int>{};
    while (reader.moveNext()) {
      final field = reader.field;
      switch (field) {
        case 1:
          text = reader.text();
        case 2:
          groupKey = GroupKeyPart.read(reader.message());
        case 4:
          contact = ContactPart.read(reader.message());
        case 5 || 18:
          location = LocationPart.read(reader.message(), isLive: field == 18);
        case 6:
          extendedText = ExtendedText.read(reader.message());
        case 12:
          protocol = ProtocolPart.read(reader.message());
        case 13:
          contacts = ContactList.read(reader.message());
        case 28:
          invite = GroupInvitePart.read(reader.message());
        case 31:
          deviceSent = DeviceSentPart.read(reader.message());
        case 35:
          contextInfo = MessageContextInfo.read(reader.message());
        case 46:
          reaction = ReactionPart.read(reader.message());
        case 49 || 60 || 64 || 111:
          poll = PollPart.read(reader.message());
        case 75:
          event = EventPart.read(reader.message());
        case 29 || 39 || 43 || 48:
          choice = _readChoice(field, reader.message()) ?? choice;
        default:
          if (_mediaKinds[field] case final kind?) {
            media = MediaMessage.read(kind, reader.message());
          } else if (_wrappers[field] case final around?) {
            final inner = _readWrapped(reader.message());
            if (inner == null) {
              otherFields.add(field);
            } else {
              wrapper = around;
              wrapped = inner;
            }
          } else {
            otherFields.add(field);
          }
      }
    }
    return Message._(
      text: text,
      extendedText: extendedText,
      media: media,
      location: location,
      contact: contact,
      contacts: contacts,
      reaction: reaction,
      poll: poll,
      invite: invite,
      event: event,
      choice: choice,
      protocol: protocol,
      deviceSent: deviceSent,
      groupKey: groupKey,
      contextInfo: contextInfo,
      wrapper: wrapper,
      wrapped: wrapped,
      otherFields: otherFields,
      source: reader.source,
    );
  }

  /// A plain text. [extendedText] is a text as well.
  final String? text;
  final ExtendedText? extendedText;
  final MediaMessage? media;
  final LocationPart? location;
  final ContactPart? contact;
  final ContactList? contacts;
  final ReactionPart? reaction;
  final PollPart? poll;
  final GroupInvitePart? invite;
  final EventPart? event;

  /// What the button said that somebody pressed. It is only read.
  final String? choice;
  final ProtocolPart? protocol;
  final DeviceSentPart? deviceSent;

  /// Comes together with a content, or alone.
  final GroupKeyPart? groupKey;
  final MessageContextInfo? contextInfo;

  /// What lies around [wrapped], the message itself.
  final MessageWrapper? wrapper;
  final Message? wrapped;

  /// The numbers of the parts that this app does not understand.
  final Set<int> otherFields;
  final Uint8List? _source;

  /// The message without what lies around it.
  Message get content => wrapped?.content ?? this;

  /// What lies around [content], from the outside to the inside.
  List<MessageWrapper> get wrappers => [
    if (wrapper case final wrapper?) ...[wrapper, ...?wrapped?.wrappers],
  ];

  /// How the message belongs to another one. It can stand on any layer.
  MessageAssociation? get association =>
      contextInfo?.association ?? wrapped?.association;

  /// What surrounds the part that this message has.
  ContextInfo? get context =>
      extendedText?.context ??
      media?.context ??
      location?.context ??
      contact?.context ??
      contacts?.context ??
      poll?.context ??
      invite?.context ??
      event?.context;

  Uint8List toBytes() {
    if (_source case final source?) return source;
    final parts = <int, Uint8List?>{
      2: groupKey?.toBytes(),
      4: contact?.toBytes(),
      6: extendedText?.toBytes(),
      12: protocol?.toBytes(),
      13: contacts?.toBytes(),
      28: invite?.toBytes(),
      31: deviceSent?.toBytes(),
      35: contextInfo?.toBytes(),
      46: reaction?.toBytes(),
      49: poll?.toBytes(),
      75: event?.toBytes(),
      if (media case final media?) media.kind.field: media.toBytes(),
      if (location case final location?)
        location.isLive ? 18 : 5: location.toBytes(),
      if (wrapped case final wrapped?)
        wrapper!.field: (ProtoWriter()..bytes(1, wrapped.toBytes())).toBytes(),
    };
    final writer = ProtoWriter()..text(1, text);
    for (final field in parts.keys.toList()..sort()) {
      writer.bytes(field, parts[field]);
    }
    return writer.toBytes();
  }
}

Message? _readWrapped(ProtoReader reader) {
  Message? message;
  while (reader.moveNext()) {
    if (reader.field == 1) message = Message.read(reader.message());
  }
  return message;
}

/// The text of the button, for the four kinds of buttons there are.
String? _readChoice(int field, ProtoReader reader) {
  String? choice;
  while (reader.moveNext()) {
    switch ((field, reader.field)) {
      case (29 || 43, 2) || (39, 1):
        choice = reader.text();
      case (48, 1):
        final body = reader.message();
        while (body.moveNext()) {
          if (body.field == 1) choice = body.text();
        }
    }
  }
  return choice;
}

final Map<int, MediaKind> _mediaKinds = {
  for (final kind in MediaKind.values) kind.field: kind,
  // A round video, and what is taken and sent at once.
  66: MediaKind.video,
  135: MediaKind.image,
  140: MediaKind.video,
};

final Map<int, MessageWrapper> _wrappers = {
  for (final wrapper in MessageWrapper.values) wrapper.field: wrapper,
};
