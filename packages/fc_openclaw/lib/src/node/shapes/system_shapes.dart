import 'package:fc_core/fc_core.dart';

import '../node_error.dart';
import '../node_operation.dart';

enum NotificationPriority { passive, active, timeSensitive }

/// Parameters of `system.notify`.
final class NotifyRequest {
  const NotifyRequest({
    required this.title,
    required this.body,
    this.isSilent = false,
    this.priority = NotificationPriority.active,
  });

  factory NotifyRequest.fromJson(JsonMap json) {
    final title = json.str('title')?.trim() ?? '';
    final body = json.str('body')?.trim() ?? '';
    if (title.isEmpty && body.isEmpty) {
      throw const NodeCommandException.invalid('empty notification');
    }
    final sound = json.str('sound')?.trim().toLowerCase();
    return NotifyRequest(
      title: title,
      body: body,
      isSilent: const {'none', 'silent', 'off', 'false', '0'}.contains(sound),
      priority:
          NotificationPriority.values.asNameMap()[json.str('priority')] ??
          NotificationPriority.active,
    );
  }

  final String title;
  final String body;
  final bool isSilent;
  final NotificationPriority priority;
}

/// A notification of another app.
typedef PostedNotification = ({
  String key,
  String packageName,
  DateTime postedAt,
  bool isOngoing,
  bool isClearable,
  String? title,
  String? text,
  String? subText,
  String? category,
  String? channelId,
});

/// Result of `notifications.list`. Without access to notifications it is an
/// empty list with [isEnabled] false, not an error.
final class PostedNotifications {
  const PostedNotifications(
    this.notifications, {
    this.isEnabled = true,
    this.isConnected = true,
  });

  /// Longer texts are cut.
  static const maxTextLength = 512;

  final List<PostedNotification> notifications;

  /// Whether the user has granted access.
  final bool isEnabled;

  /// Whether the system has started the listener.
  final bool isConnected;

  JsonMap toJson() => {
    'enabled': isEnabled,
    'connected': isConnected,
    'count': notifications.length,
    'notifications': [
      for (final n in notifications)
        {
          'key': n.key,
          'packageName': n.packageName,
          'postTimeMs': n.postedAt.millisecondsSinceEpoch,
          'isOngoing': n.isOngoing,
          'isClearable': n.isClearable,
          'title': ?_cut(n.title),
          'text': ?_cut(n.text),
          'subText': ?_cut(n.subText),
          'category': ?n.category,
          'channelId': ?n.channelId,
        },
    ],
  };

  static String? _cut(String? text) =>
      text == null || text.length <= maxTextLength
      ? text
      : text.substring(0, maxTextLength);
}

enum NotificationActionKind { open, dismiss, reply }

/// Parameters of `notifications.actions`.
final class NotificationAction {
  const NotificationAction({
    required this.key,
    required this.action,
    this.replyText,
  });

  factory NotificationAction.fromJson(JsonMap json) {
    final key = json.text('key');
    if (key == null) throw const NodeCommandException.invalid('key required');
    final action = NotificationActionKind.values
        .asNameMap()[json.str('action')];
    if (action == null) {
      throw const NodeCommandException.invalid(
        'action required (open|dismiss|reply)',
      );
    }
    final reply = json.text('replyText');
    if (action == NotificationActionKind.reply && reply == null) {
      throw const NodeCommandException.invalid(
        'replyText required for reply action',
      );
    }
    return NotificationAction(key: key, action: action, replyText: reply);
  }

  final String key;
  final NotificationActionKind action;
  final String? replyText;

  /// The result of having done it.
  JsonMap toResult() => {'ok': true, 'key': key, 'action': action.name};
}

/// Parameters of `sms.send`.
final class SmsMessage {
  const SmsMessage({required this.to, required this.text});

  factory SmsMessage.fromJson(JsonMap json) => SmsMessage(
    to:
        json.text('to')?.trim() ??
        (throw const NodeCommandException.invalid(
          "'to' phone number required",
        )),
    text:
        json.text('message') ??
        (throw const NodeCommandException.invalid("'message' text required")),
  );

  final String to;
  final String text;

  JsonMap toResult() => {'ok': true, 'to': to};
}

/// Parameters of `sms.search`.
final class SmsQuery {
  const SmsQuery({
    this.from,
    this.until,
    this.contactName,
    this.phoneNumber,
    this.keyword,
    this.type,
    this.isRead,
    this.limit = 25,
    this.offset = 0,
  });

  factory SmsQuery.fromJson(JsonMap json) => SmsQuery(
    from: _ms(json, 'startTime'),
    until: _ms(json, 'endTime'),
    contactName: json.text('contactName'),
    phoneNumber: json.text('phoneNumber'),
    keyword: json.text('keyword'),
    type: json.integer('type'),
    isRead: json.boolean('isRead'),
    limit: clampedInt(json, 'limit', orElse: 25, min: 1, max: 200),
    offset: clampedInt(json, 'offset', orElse: 0, min: 0, max: 1 << 31),
  );

  final DateTime? from;
  final DateTime? until;
  final String? contactName;
  final String? phoneNumber;
  final String? keyword;

  /// Message type of Android's SMS provider: 1 received, 2 sent.
  final int? type;
  final bool? isRead;
  final int limit;
  final int offset;

  static DateTime? _ms(JsonMap json, String key) {
    final ms = json.integer(key);
    return ms == null || ms.abs() > 8640000000000000
        ? null
        : DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
  }
}

typedef SmsRecord = ({
  int id,
  int threadId,
  String address,
  String? person,
  DateTime date,
  DateTime? dateSent,
  bool isRead,
  int type,
  String body,
  int status,
});

/// Result of `sms.search`.
final class SmsRecords {
  const SmsRecords(this.messages);

  final List<SmsRecord> messages;

  JsonMap toJson() => {
    'ok': true,
    'count': messages.length,
    'messages': [
      for (final m in messages)
        {
          'id': m.id,
          'threadId': m.threadId,
          'address': m.address,
          'person': ?m.person,
          'date': m.date.millisecondsSinceEpoch,
          'dateSent': ?m.dateSent?.millisecondsSinceEpoch,
          'read': m.isRead,
          'type': m.type,
          'body': m.body,
          'status': m.status,
        },
    ],
  };
}

/// Parameters of `system.which`.
final class WhichQuery {
  const WhichQuery(this.names);

  factory WhichQuery.fromJson(JsonMap json) {
    final names = [
      for (final name in json.strings('bins'))
        if (name.trim().isNotEmpty) name.trim(),
    ];
    if (names.isEmpty) {
      throw const NodeCommandException.invalid('bins required');
    }
    return WhichQuery(names);
  }

  final List<String> names;
}

/// Parameters of `system.run`.
///
/// The gateway has asked its owner only if [isApproved] says so. The phone has
/// the last word and must apply its own rules first.
final class RunRequest {
  const RunRequest({
    required this.argv,
    this.cwd,
    this.environment = const {},
    this.timeout,
    this.agentId,
    this.sessionKey,
    this.runId,
    this.isApproved = false,
  });

  factory RunRequest.fromJson(JsonMap json) {
    final argv = json.strings('command');
    if (argv.isEmpty || argv.length != json.list('command').length) {
      throw const NodeCommandException.invalid('command required');
    }
    final timeoutMs = json.integer('timeoutMs');
    final env = json.object('env') ?? const {};
    return RunRequest(
      argv: argv,
      cwd: json.text('cwd'),
      environment: {
        for (final e in env.entries)
          if (e.value case final String value) e.key: value,
      },
      timeout: timeoutMs == null || timeoutMs <= 0
          ? null
          : Duration(milliseconds: timeoutMs),
      agentId: json.text('agentId'),
      sessionKey: json.text('sessionKey'),
      runId: json.text('runId'),
      isApproved: json.flag('approved'),
    );
  }

  final List<String> argv;
  final String? cwd;
  final Map<String, String> environment;
  final Duration? timeout;
  final String? agentId;
  final String? sessionKey;
  final String? runId;
  final bool isApproved;
}

/// Result of `system.run`.
final class RunResult {
  const RunResult({
    required this.stdout,
    required this.stderr,
    this.exitCode,
    this.timedOut = false,
    this.error,
  });

  final String stdout;
  final String stderr;

  /// Null if the process did not exit by itself.
  final int? exitCode;
  final bool timedOut;

  /// Why the process could not be started.
  final String? error;

  JsonMap toJson() => {
    'exitCode': ?exitCode,
    'timedOut': timedOut,
    'success': exitCode == 0 && !timedOut && error == null,
    'stdout': stdout,
    'stderr': stderr,
    // The one member that must be present even without a value.
    'error': error,
  };
}
