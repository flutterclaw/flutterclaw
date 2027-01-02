import 'package:meta/meta.dart';

import 'cron_trigger.dart';

/// A message in a messenger, for [MessageCame].
@immutable
final class ChatMessage {
  const ChatMessage({
    required this.channel,
    required this.chat,
    required this.id,
    required this.text,
    this.sender = '',
    this.chatName = '',
  });

  final String channel;
  final String chat;

  /// Of the message, unique in its conversation.
  final String id;
  final String text;
  final String sender;
  final String chatName;
}

/// What became of something that was sent to the address of a routine.
enum HookAnswer {
  /// It is stored, and the routine runs in a moment.
  accepted,

  /// There is no such routine, or the key is not its key.
  refused,

  /// The routine is paused, or routines are turned off.
  off,

  /// Too much is waiting already.
  full,
}

/// What a trigger found the last times.
@immutable
final class TriggerState {
  const TriggerState({
    this.lookedAt,
    this.changedAt,
    this.problem,
    this.hasHookKey = false,
  });

  /// When the phone looked last.
  final DateTime? lookedAt;

  /// When something happened last.
  final DateTime? changedAt;

  /// Why nothing can be noticed at the moment, in words for the user.
  final String? problem;

  /// Whether a webhook has a key. Without one nothing can come in.
  final bool hasHookKey;
}

/// What somebody who asks gets to know about a page, a file or an inbox now.
@immutable
final class LookAnswer {
  const LookAnswer(this.outcome, {this.text = ''});

  final LookOutcome outcome;

  /// The changes or what the first look saw, which are text of strangers, or why
  /// nothing could be seen.
  final String text;
}

enum LookOutcome {
  /// Nothing was known to compare with. Later looks are compared with this one.
  first,
  same,
  changed,

  /// The routine changed the file itself, which does not count.
  own,

  /// The page or file could not be read.
  unseen,
}

/// What makes routines start by themselves apart from the time.
abstract interface class CronTriggers {
  TriggerState stateOf(String jobId);

  /// Makes a key for the webhook of a routine; the one before stops working.
  /// The key is returned this one time and can be read nowhere afterwards.
  Future<String> renewHookKey(String jobId);

  /// Whether [key] opens the webhook of [jobId], to ask before anything that
  /// was sent is read.
  bool isHookKey(String jobId, String key);

  /// Takes what a program sent to the webhook of [jobId]. It is on disk when
  /// this returns. The same [eventId] counts once.
  HookAnswer receiveHook(
    String jobId, {
    required String key,
    required String body,
    String? eventId,
  });

  /// Tells of a [message] of somebody who may write to an agent. Costs nothing
  /// when no routine waits for one.
  void messageCame(ChatMessage message);

  /// Looks now at what [jobId] watches and says whether it changed since the
  /// last look. The task does not run, and the next regular look finds the same
  /// change.
  Future<LookAnswer> lookNow(String jobId);

  /// What the first look for [jobId] found, which begins by itself when a job is
  /// made or watches something else. Waits for it while it goes on. Null when
  /// nobody has looked yet, as without a connection.
  Future<LookAnswer?> firstLook(String jobId);
}
