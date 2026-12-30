import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart' show SenderRequest;

/// Somebody about whom the owner has to decide, as `SenderDesk` keeps them.
final class WaitingSender {
  WaitingSender({
    required this.id,
    required this.senderId,
    required this.aliases,
    required this.name,
    required this.handle,
    required this.code,
    required this.isGroup,
    required this.mayBeOwner,
    required this.isAnswered,
    required this.wasAsked,
    required this.preview,
    required this.sentAt,
    required this.createdAt,
    required this.chatId,
    required this.threadId,
    this.repliedAt,
  });

  static WaitingSender? tryParse(JsonMap json) {
    try {
      final repliedAt = json.integer('replied_at');
      final sentAt = json.integer('sent_at');
      return WaitingSender(
        id: json.requireStr('id'),
        senderId: json.requireStr('sender'),
        aliases: {...json.strings('aliases')},
        name: json.str('name'),
        handle: json.str('handle'),
        code: json.requireStr('code'),
        isGroup: json.flag('group'),
        mayBeOwner: json.flag('may_be_owner'),
        isAnswered: json.flag('answered'),
        wasAsked: json.flag('was_asked'),
        preview: json.str('preview') ?? '',
        sentAt: sentAt == null ? null : _time(sentAt),
        createdAt: _time(json.requireInt('created_at')),
        chatId: json.requireStr('chat'),
        threadId: json.str('thread'),
        repliedAt: repliedAt == null ? null : _time(repliedAt),
      );
    } on JsonShapeError {
      // They can write again.
      return null;
    }
  }

  static DateTime _time(int milliseconds) =>
      DateTime.fromMillisecondsSinceEpoch(milliseconds, isUtc: true);

  final String id;

  /// The sender, or the chat of a group.
  final String senderId;

  /// Other ids of the sender, which the owner may know them by.
  final Set<String> aliases;
  final String? name;
  final String? handle;
  final String code;
  final bool isGroup;

  /// See [SenderRequest].
  bool mayBeOwner;
  final bool isAnswered;
  final bool wasAsked;
  final String preview;
  final DateTime? sentAt;
  final DateTime createdAt;
  final String chatId;
  final String? threadId;
  DateTime? repliedAt;

  Set<String> get ids => {senderId, ...aliases};

  SenderRequest request(String channel) => SenderRequest(
    id: id,
    channel: channel,
    senderId: senderId,
    code: code,
    createdAt: createdAt,
    senderName: name,
    senderHandle: handle,
    isGroup: isGroup,
    mayBeOwner: mayBeOwner,
    isAnswered: isAnswered,
    wasAsked: wasAsked,
    preview: preview,
    sentAt: sentAt,
  );

  JsonMap toJson() => withoutNulls({
    'id': id,
    'sender': senderId,
    'aliases': aliases.isEmpty ? null : [...aliases],
    'name': name,
    'handle': handle,
    'code': code,
    'group': isGroup,
    'may_be_owner': mayBeOwner ? true : null,
    'answered': isAnswered ? true : null,
    'was_asked': wasAsked ? true : null,
    'preview': preview,
    'sent_at': sentAt?.millisecondsSinceEpoch,
    'created_at': createdAt.millisecondsSinceEpoch,
    'chat': chatId,
    'thread': threadId,
    'replied_at': repliedAt?.millisecondsSinceEpoch,
  });
}
