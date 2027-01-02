import 'package:fc_whatsapp/fc_whatsapp.dart';

import '../adapter/channel_event.dart';
import 'whatsapp_gate.dart';
import 'whatsapp_ids.dart';

/// The event [message] is for the core, or null when it is none of the agent's
/// business.
///
/// With the owner's own number that is what everybody writes whom they have not
/// added. It is decided here, before anything is logged, stored or answered.
ChannelEvent? eventOf(
  WaMessage message, {
  required WhatsAppGate gate,
  required OwnIds own,
  required WhatsAppClient client,
}) {
  final WaMessage(:key) = message;
  final isToOneself = key.isOurs && own.contains(key.chat);
  if (message.isFromThisDevice || !isPersonOrGroup(key.chat)) return null;
  // The old and the new phone would answer each other for ever.
  if (message.isFromAgent) return null;
  final isByOwner = key.isOurs || own.contains(key.sender);
  // In a group that the owner has added they can ask the agent too. To a person
  // they write as themselves.
  final isInOwnGroup =
      isByOwner &&
      key.chat.isGroup &&
      gate.isOwnersNumber &&
      gate.answersIn(key.chat);
  final reaction = message.reaction;
  if ((isByOwner || own.contains(key.chat)) && !isToOneself && !isInOwnGroup) {
    return reaction == null ? _byHand(message, gate) : null;
  }

  final sender = isToOneself || isInOwnGroup
      ? _owner(message, own)
      : _somebody(message);
  final chat = key.chat.isGroup
      ? ChatRef(
          id: key.chat.value,
          kind: ChatKind.group,
          title: message.chatTitle,
        )
      : ChatRef(
          id: isToOneself ? own.chat.value : sender.id,
          kind: ChatKind.direct,
        );
  if (!isToOneself && !isInOwnGroup && !gate.letsIn(chat, sender)) return null;
  if (reaction != null) {
    return ReactionGiven(
      id: _shortened('${sender.id}:${key.id}'),
      chat: chat,
      sender: sender,
      at: message.at,
      messageId: reaction.messageId,
      emoji: reaction.emoji,
    );
  }
  final text = _withoutOwnMentions(message, own);
  return MessageReceived(
    // Only the sender makes sure that an id is not used twice.
    id: _shortened('${sender.id}:${key.id}'),
    messageId: replyIdOf(key),
    chat: chat,
    sender: sender,
    at: message.at,
    text: message.isForwarded ? '' : text,
    forwarded: [if (message.isForwarded) ForwardedMessage(text: text)],
    files: _filesOf(message.files, client, isForwarded: message.isForwarded),
    quoted: switch (message.quoted) {
      final quoted? => QuotedMessage(
        id: replyIdOf(quoted.key),
        text: quoted.text,
        files: _filesOf(quoted.files, client, isForwarded: false),
        authorName: _writerOf(quoted, message, own, sender),
        isOurs: quoted.isFromThisDevice,
        isBySender:
            quoted.isByHand &&
            !quoted.isFromThisDevice &&
            _isBySender(quoted, message),
      ),
      null => null,
    },
    isForUs:
        !key.chat.isGroup ||
        message.mentions.any(own.contains) ||
        (message.quoted?.isFromThisDevice ?? false) ||
        text.startsWith('/'),
  );
}

/// What the owner writes to others is no task. To somebody who gets answers it
/// says that they had one now.
AnsweredByOwner? _byHand(WaMessage message, WhatsAppGate gate) {
  final WaMessage(:key, :at) = message;
  final isToPerson = key.isOurs && !key.chat.isGroup;
  if (!isToPerson || !gate.isOwnersNumber || !gate.answersIn(key.chat)) {
    return null;
  }
  return AnsweredByOwner(
    id: _shortened('${OwnIds.sender}:${key.id}'),
    chat: ChatRef(id: key.chat.value, kind: ChatKind.direct),
    sender: WhatsAppGate.personOf(key.chat),
    at: at,
  );
}

/// What a reply needs to name the message it answers.
String replyIdOf(WaMessageKey key) => '${key.id}:${key.sender.value}';

/// The reverse of [replyIdOf], for a message in [chat].
WaMessageKey? keyOfReply(String? replyTo, WaChatId chat) {
  final split = replyTo?.indexOf(':') ?? -1;
  if (split < 1 || split + 1 >= replyTo!.length) return null;
  return WaMessageKey(
    chat: chat,
    id: replyTo.substring(0, split),
    sender: WaChatId(replyTo.substring(split + 1)),
  );
}

SenderRef _owner(WaMessage message, OwnIds own) => SenderRef(
  id: OwnIds.sender,
  name: message.senderName,
  aliases: {own.number, ...own.values},
);

SenderRef _somebody(WaMessage message) {
  final ids = {message.key.sender, ...message.senderAliases};
  // The number is what the owner knows and types, so it goes first.
  final known = ids.where((id) => id.number != null).firstOrNull;
  final id = known ?? message.key.sender;
  return SenderRef(
    id: id.value,
    name: message.senderName,
    handle: switch (id.number) {
      final number? => '+$number',
      null => null,
    },
    aliases: {
      for (final other in ids)
        if (other != id) other.value,
      ...numbersOf(id),
    },
  );
}

String? _writerOf(
  WaQuoted quoted,
  WaMessage message,
  OwnIds own,
  SenderRef sender,
) {
  final writer = quoted.key.sender;
  if (quoted.key.isOurs || own.contains(writer)) return '+${own.number}';
  if (_isBySender(quoted, message)) return sender.name ?? sender.handle;
  return switch (writer.number) {
    final number? => '+$number',
    null => null,
  };
}

bool _isBySender(WaQuoted quoted, WaMessage message) {
  final writer = quoted.key.sender;
  return writer == message.key.sender || message.senderAliases.contains(writer);
}

/// Without the `@34600000000` that made the message one for us. The names of
/// others stay.
String _withoutOwnMentions(WaMessage message, OwnIds own) {
  var text = message.text;
  if (!message.mentions.any(own.contains)) return text;
  for (final id in own.values) {
    final name = '@${id.substring(0, id.indexOf('@'))}';
    text = text.replaceAll(RegExp('${RegExp.escape(name)}(?!\\d) ?'), '');
  }
  return text.trim();
}

List<IncomingFile> _filesOf(
  List<WaFile> files,
  WhatsAppClient client, {
  required bool isForwarded,
}) => [
  for (final file in files)
    // A line of the text already says what it shows.
    if (file.kind != WaFileKind.sticker)
      _fileOf(file, client, isForwarded: isForwarded),
];

IncomingFile _fileOf(
  WaFile file,
  WhatsAppClient client, {
  required bool isForwarded,
}) {
  final type = file.mimeType.split(';').first.trim().toLowerCase();
  return IncomingFile(
    name: switch (file.name?.trim()) {
      final name? when name.isNotEmpty => name,
      _ => '${_nameOf(file.kind)}.${_extensionOf(type)}',
    },
    mimeType: type.isEmpty ? 'application/octet-stream' : type,
    bytes: file.bytes,
    isVoiceNote: file.kind == WaFileKind.voice && !isForwarded,
    open: (cancel) => client.download(file, cancel),
  );
}

String _nameOf(WaFileKind kind) => switch (kind) {
  WaFileKind.image || WaFileKind.sticker => 'photo',
  WaFileKind.video => 'video',
  WaFileKind.audio => 'audio',
  WaFileKind.voice => 'voice',
  WaFileKind.document => 'file',
};

String _extensionOf(String mimeType) => switch (mimeType) {
  'image/jpeg' => 'jpg',
  'audio/ogg' => 'ogg',
  'audio/mpeg' => 'mp3',
  'audio/mp4' => 'm4a',
  'text/plain' => 'txt',
  'application/pdf' => 'pdf',
  _ => switch (mimeType.split('/').last.replaceAll(RegExp('[^a-z0-9]'), '')) {
    final end when end.isNotEmpty && end.length <= 5 => end,
    _ => 'bin',
  },
};

/// A stranger chooses the ids of their messages.
String _shortened(String id) => id.length <= 200 ? id : id.substring(0, 200);
