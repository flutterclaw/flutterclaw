import 'package:meta/meta.dart';

import 'cron.dart';
import 'prompt.dart';

/// A reminder that comes as a message in the private chat of the owner where they
/// asked for it. The text is finished: at its time no agent and no model is
/// needed.
///
/// The phone shows the same one as a notification and keeps that by itself, where
/// it may show any.
@immutable
final class ChatReminder {
  const ChatReminder({
    required this.id,
    required this.agentId,
    required this.target,
    required this.title,
    required this.schedule,
    required this.nextAt,
    required this.createdAt,
    this.sessionId,
    this.body = '',
    this.isSilent = false,
  });

  /// Begins the id of one that the phone does not show.
  static const String chatOnly = 'chat-reminder:';

  /// The one the notification of the phone has, or begins with [chatOnly].
  final String id;
  final String agentId;
  final String? sessionId;
  final DeliveryTarget target;
  final String title;
  final String body;

  /// A [RunOnce] or [RunOnCron].
  final CronSchedule schedule;
  final DateTime nextAt;
  final DateTime createdAt;
  final bool isSilent;

  bool get isOnPhone => !id.startsWith(chatOnly);

  ChatReminder comingAt(DateTime next) => ChatReminder(
    id: id,
    agentId: agentId,
    sessionId: sessionId,
    target: target,
    title: title,
    body: body,
    schedule: schedule,
    nextAt: next,
    createdAt: createdAt,
    isSilent: isSilent,
  );
}
