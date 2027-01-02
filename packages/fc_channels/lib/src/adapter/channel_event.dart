import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

/// Messages that waited longer than this for the phone are not answered: the
/// conversation has moved on.
const Duration oldestDirectMessage = Duration(hours: 24);
const Duration oldestGroupMessage = Duration(hours: 1);

enum ChatKind {
  direct,
  group,

  /// A direct chat with somebody whom the owner has not let in, where everybody
  /// gets an answer. Only the core says so: an adapter reports it as [direct].
  stranger,
}

/// A conversation on a channel.
@immutable
final class ChatRef {
  const ChatRef({
    required this.id,
    required this.kind,
    this.threadId,
    this.title,
    this.formerly = const [],
  });

  /// What the channel needs to send something there. Opaque to everybody else.
  final String id;
  final ChatKind kind;

  /// Topic or thread, when it is a conversation of its own.
  final String? threadId;
  final String? title;

  /// Where the same conversation could have been before: version 1 knew less about
  /// a chat than this adapter does. If there is one, it goes on here.
  final List<ChatRef> formerly;

  /// Nothing goes on with that: it is another conversation of the same person.
  ChatRef withKind(ChatKind kind) =>
      ChatRef(id: id, kind: kind, threadId: threadId, title: title);
}

/// Somebody on a channel.
@immutable
final class SenderRef {
  const SenderRef({
    required this.id,
    this.name,
    this.handle,
    this.aliases = const {},
    this.isBot = false,
  });

  /// Never changes, unlike a name or a handle. The owner's rules refer to it.
  final String id;
  final String? name;
  final String? handle;

  /// Other ids of the same person, such as the two addresses WhatsApp uses.
  final Set<String> aliases;
  final bool isBot;
}

/// A file that came with a message and has not been downloaded.
@immutable
final class IncomingFile {
  const IncomingFile({
    required this.name,
    required this.mimeType,
    required this.open,
    this.bytes,
    this.isVoiceNote = false,
    this.limit,
  });

  final String name;
  final String mimeType;

  /// Size as the channel reports it.
  final int? bytes;

  /// Whether the sender spoke it. What is said then counts as their message.
  final bool isVoiceNote;

  /// The most that the service hands out, when that is less than a message can
  /// carry.
  final FileTooLarge? limit;

  /// The same as a file that somebody else made.
  IncomingFile asForwarded() => IncomingFile(
    name: name,
    mimeType: mimeType,
    open: open,
    bytes: bytes,
    limit: limit,
  );

  /// Downloads the content. Called only once the sender was accepted, because
  /// it costs the owner's data. Every call starts from the beginning.
  final Stream<List<int>> Function(CancelToken cancel) open;
}

/// A file is above a limit of [bytes].
final class FileTooLarge implements Exception {
  const FileTooLarge(this.bytes, this.reason);

  final int bytes;

  /// For the model, which passes it on.
  final String reason;

  @override
  String toString() => 'FileTooLarge: $reason';
}

/// The message somebody replies to.
@immutable
final class QuotedMessage {
  const QuotedMessage({
    required this.id,
    this.text = '',
    this.files = const [],
    this.authorName,
    this.isOurs = false,
    this.isBySender = false,
  });

  /// As in [MessageReceived.messageId], for a message of the same chat.
  final String id;
  final String text;

  /// The files that came with it.
  final List<IncomingFile> files;
  final String? authorName;

  /// Whether the agent wrote it.
  final bool isOurs;

  /// Whether the sender of the reply wrote it, so that it is worth as much as
  /// what they write now. False for what they had forwarded, and when that is
  /// not known.
  final bool isBySender;
}

/// Something the sender passed on without having written it, such as a
/// forwarded message.
@immutable
final class ForwardedMessage {
  const ForwardedMessage({this.text = '', this.authorName});

  /// Empty when it held only files, which are among the files of the message.
  final String text;

  /// Null when the service does not say who wrote it.
  final String? authorName;
}

/// Something that arrived on a channel.
///
/// Strangers can write to a bot, so nothing in here is trusted. Adapters report
/// every event they understand and leave it to the core to decide what may
/// reach the agent.
@immutable
sealed class ChannelEvent {
  const ChannelEvent({
    required this.id,
    required this.chat,
    required this.sender,
    required this.at,
  });

  /// Unique within the channel account and the same when the service repeats the
  /// event.
  final String id;
  final ChatRef chat;
  final SenderRef sender;

  /// When it happened, according to the service.
  final DateTime at;

  /// The same in [chat].
  ChannelEvent inChat(ChatRef chat);
}

final class MessageReceived extends ChannelEvent {
  const MessageReceived({
    required super.id,
    required super.chat,
    required super.sender,
    required super.at,
    this.messageId,
    this.text = '',
    this.files = const [],
    this.quoted,
    this.forwarded = const [],
    this.isForUs = true,
    this.isUnreadable = false,
    this.isForOthers = false,
    this.isFollowUp = false,
    this.isUnseen = false,
  });

  /// To reply to it, when that differs from [id].
  final String? messageId;

  /// What the sender wrote, never what others did: that is in [quoted] and
  /// [forwarded]. Plain text or Markdown, without the mention of the bot that made
  /// [isForUs] true. A command starts with a slash, also when the channel has a
  /// form of its own for them.
  final String text;
  final List<IncomingFile> files;
  final QuotedMessage? quoted;
  final List<ForwardedMessage> forwarded;

  /// [text] and [forwarded] together, for people.
  String get shownText => [
    if (text.trim().isNotEmpty) text,
    for (final ForwardedMessage(:text, :authorName) in forwarded)
      [
        // A name can hold anything; it must not end the line or the bracket.
        if (authorName?.replaceAll(RegExp(r'[\[\]\s]+'), ' ') case final name?)
          '[Forwarded from $name]'
        else
          '[Forwarded message]',
        if (text.trim().isNotEmpty) text,
      ].join('\n'),
  ].join('\n');

  /// Whether the message addresses the bot: a direct chat, a mention, a reply to
  /// one of its messages, or a command.
  final bool isForUs;

  /// Whether somebody sent something that the channel has no words and no files
  /// for. Its sender is told so, and nothing else becomes of it.
  final bool isUnreadable;

  /// Whether it names or answers other people, and not the bot. Only messengers
  /// where the agent goes on talking in a thread say so.
  final bool isForOthers;

  /// Whether only the core takes it as addressed to the bot, because it goes on
  /// with a talk.
  final bool isFollowUp;

  /// Whether the messenger shows it to nobody else in a group, like a command of
  /// Slack.
  final bool isUnseen;

  /// Who alone is to see what the app itself answers. Null for everybody.
  String? get answeredOnlyFor =>
      isUnseen && chat.kind == ChatKind.group ? sender.id : null;

  @override
  MessageReceived inChat(ChatRef chat) => _with(chat: chat);

  /// The same as a part of the talk that the agent has with the sender.
  MessageReceived asFollowUp() => _with(isForUs: true, isFollowUp: true);

  /// The same with other words of the sender.
  MessageReceived saying(String text) => _with(text: text);

  MessageReceived _with({
    ChatRef? chat,
    String? text,
    bool? isForUs,
    bool? isFollowUp,
  }) => MessageReceived(
    id: id,
    chat: chat ?? this.chat,
    sender: sender,
    at: at,
    messageId: messageId,
    text: text ?? this.text,
    files: files,
    quoted: quoted,
    forwarded: forwarded,
    isForUs: isForUs ?? this.isForUs,
    isUnreadable: isUnreadable,
    isForOthers: isForOthers,
    isFollowUp: isFollowUp ?? this.isFollowUp,
    isUnseen: isUnseen,
  );
}

/// The sender changed the words of a message that they had sent.
final class MessageEdited extends ChannelEvent {
  const MessageEdited({
    required super.id,
    required super.chat,
    required super.sender,
    required super.at,
    required this.originalId,
    required this.text,
    this.messageId,
    this.isForUs = true,
  });

  /// [MessageReceived.id] of the message. The event has an id of its own, and
  /// the next change another one.
  final String originalId;

  /// See [MessageReceived.messageId], which stays the same.
  final String? messageId;

  /// What it says now, like [MessageReceived.text].
  final String text;

  /// Whether it addresses the bot as it is now.
  final bool isForUs;

  @override
  MessageEdited inChat(ChatRef chat) => MessageEdited(
    id: id,
    chat: chat,
    sender: sender,
    at: at,
    originalId: originalId,
    text: text,
    messageId: messageId,
    isForUs: isForUs,
  );

  /// The new words as a message of their own.
  MessageReceived get asMessage => MessageReceived(
    id: id,
    chat: chat,
    sender: sender,
    at: at,
    messageId: messageId,
    text: text,
    isForUs: isForUs,
  );
}

/// The user tapped a button of an earlier question.
final class ButtonPressed extends ChannelEvent {
  const ButtonPressed({
    required super.id,
    required super.chat,
    required super.sender,
    required super.at,
    required this.value,
    this.messageId,
  });

  /// `ChannelButton.value` of the button. Can be forged on some channels.
  final String value;
  final String? messageId;

  @override
  ButtonPressed inChat(ChatRef chat) => ButtonPressed(
    id: id,
    chat: chat,
    sender: sender,
    at: at,
    value: value,
    messageId: messageId,
  );
}

/// Somebody put an emoji on a message of the agent. The thread of [chat] is
/// missing where a messenger does not say it.
final class ReactionGiven extends ChannelEvent {
  const ReactionGiven({
    required super.id,
    required super.chat,
    required super.sender,
    required super.at,
    required this.messageId,
    required this.emoji,
  });

  /// As in [QuotedMessage.id].
  final String messageId;
  final String emoji;

  @override
  ReactionGiven inChat(ChatRef chat) => ReactionGiven(
    id: id,
    chat: chat,
    sender: sender,
    at: at,
    messageId: messageId,
    emoji: emoji,
  );
}

/// The user stopped the answer in progress with a control of the channel.
final class StopRequested extends ChannelEvent {
  const StopRequested({
    required super.id,
    required super.chat,
    required super.sender,
    required super.at,
  });

  @override
  StopRequested inChat(ChatRef chat) =>
      StopRequested(id: id, chat: chat, sender: sender, at: at);
}

/// The owner wrote to [sender] themselves, from the account that the agent
/// shares with them. So what the agent is still working on for that person comes
/// too late.
final class AnsweredByOwner extends ChannelEvent {
  const AnsweredByOwner({
    required super.id,
    required super.chat,
    required super.sender,
    required super.at,
  });

  @override
  AnsweredByOwner inChat(ChatRef chat) =>
      AnsweredByOwner(id: id, chat: chat, sender: sender, at: at);
}
