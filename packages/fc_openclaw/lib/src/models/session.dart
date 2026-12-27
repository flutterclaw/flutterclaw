import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import 'system.dart';

/// A row of the session list.
@immutable
final class SessionInfo {
  const SessionInfo({
    required this.key,
    this.sessionId,
    this.agentId,
    this.kind,
    this.label,
    this.title,
    this.preview,
    this.channel,
    this.updatedAt,
    this.model,
    this.modelProvider,
    this.thinkingLevel,
    this.permissionMode,
    this.totalTokens,
    this.contextTokens,
    this.hasActiveRun = false,
    this.activeRunIds = const [],
    this.isUnread = false,
    this.isPinned = false,
    this.isArchived = false,
    this.isMain = false,
    this.failedAt,
  });

  /// Throws [JsonShapeError] without a key.
  factory SessionInfo.fromJson(JsonMap json) => SessionInfo(
    key: json.str('key') ?? json.requireStr('sessionKey'),
    sessionId: json.text('sessionId'),
    agentId: json.text('agentId'),
    kind: json.text('kind'),
    label: json.text('label'),
    title: json.text('displayName') ?? json.text('derivedTitle'),
    preview: json.text('lastMessagePreview'),
    channel: json.text('channel'),
    updatedAt: readMs(json, 'updatedAt'),
    model: json.text('model'),
    modelProvider: json.text('modelProvider'),
    thinkingLevel: json.text('thinkingLevel'),
    permissionMode: json.text('permissionMode'),
    totalTokens: json.integer('totalTokens'),
    contextTokens: json.integer('contextTokens'),
    hasActiveRun: json.flag('hasActiveRun'),
    activeRunIds: json.strings('activeRunIds'),
    isUnread: json.flag('unread'),
    isPinned: json.flag('pinned'),
    isArchived: json.flag('archived'),
    isMain: json.flag('isMain'),
    failedAt:
        _failures.contains(json.str('status')) && !json.flag('hasActiveRun')
        ? readMs(json, 'endedAt') ?? readMs(json, 'updatedAt')
        : null,
  );

  /// What the gateway calls a last run that brought no answer. One that somebody
  /// stopped is `killed`.
  static const Set<String> _failures = {'failed', 'timeout'};

  /// `agent:<agent id>:<rest>`; the stable name of the session.
  final String key;

  /// Changes when the session is reset.
  final String? sessionId;
  final String? agentId;

  /// `direct`, `group`, `global` or `unknown`.
  final String? kind;

  /// Name given by the user.
  final String? label;

  /// Name chosen by the gateway.
  final String? title;
  final String? preview;

  /// Where the chat takes place, such as `telegram`.
  final String? channel;
  final DateTime? updatedAt;
  final String? model;
  final String? modelProvider;
  final String? thinkingLevel;

  /// `read-only`, `guarded`, `workspace` or `full`.
  final String? permissionMode;

  /// Tokens in the context at the last run.
  final int? totalTokens;

  /// Size of the model's context window in tokens.
  final int? contextTokens;
  final bool hasActiveRun;
  final List<String> activeRunIds;
  final bool isUnread;
  final bool isPinned;
  final bool isArchived;
  final bool isMain;

  /// When the last run ended in a failure, if it did.
  final DateTime? failedAt;

  String get displayName => label ?? title ?? key;
}

/// A page of the session list.
@immutable
final class SessionPage {
  const SessionPage({
    required this.sessions,
    required this.total,
    this.nextOffset,
  });

  factory SessionPage.fromJson(JsonMap json) {
    final sessions = [
      for (final row in json.objects('sessions'))
        if (row.text('key') != null) SessionInfo.fromJson(row),
    ];
    return SessionPage(
      sessions: sessions,
      total:
          json.integer('totalCount') ??
          json.integer('count') ??
          sessions.length,
      nextOffset: json.flag('hasMore') ? json.integer('nextOffset') : null,
    );
  }

  final List<SessionInfo> sessions;
  final int total;

  /// Offset of the next page, or null on the last one.
  final int? nextOffset;
}

/// Something about a session changed. Only what is known is set; load the row
/// again for the rest.
@immutable
final class SessionChange {
  const SessionChange({
    required this.key,
    this.reason,
    this.phase,
    this.runId,
    this.session,
  });

  factory SessionChange.fromJson(JsonMap json) {
    final row = json.object('session') ?? json;
    final hasRow = row.text('key') != null || row.text('sessionKey') != null;
    return SessionChange(
      key: json.text('sessionKey') ?? row.text('key'),
      reason: json.text('reason'),
      phase: json.text('phase'),
      runId: json.text('runId'),
      session: hasRow && row.integer('updatedAt') != null
          ? SessionInfo.fromJson(row)
          : null,
    );
  }

  /// Null when the change concerns the list as a whole.
  final String? key;

  /// Such as `create`, `patch`, `delete`, `reset`, `participants`.
  final String? reason;

  /// Such as `start`, `end`, `error` for a run, or `message`.
  final String? phase;
  final String? runId;

  /// The row as of now, if the gateway sent it along.
  final SessionInfo? session;

  bool get isDeletion => reason == 'delete' || reason == 'deleted';
}

/// Settings to change; a field that is not given stays as it is.
@immutable
final class SessionPatch {
  const SessionPatch({
    this.label = const Keep(),
    this.model = const Keep(),
    this.thinkingLevel = const Keep(),
    this.permissionMode = const Keep(),
    this.isPinned,
    this.isArchived,
    this.isUnread,
    this.expectedSessionId,
  });

  final Change<String> label;

  /// `provider/model`.
  final Change<String> model;
  final Change<String> thinkingLevel;
  final Change<String> permissionMode;
  final bool? isPinned;

  /// Needs [expectedSessionId], so that a chat reset meanwhile is not archived
  /// by mistake.
  final bool? isArchived;
  final bool? isUnread;
  final String? expectedSessionId;

  JsonMap toJson(String key) => {
    'key': key,
    ...label.entry('label'),
    ...model.entry('model'),
    ...thinkingLevel.entry('thinkingLevel'),
    ...permissionMode.entry('permissionMode'),
    'pinned': ?isPinned,
    'archived': ?isArchived,
    'unread': ?isUnread,
    'expectedSessionId': ?expectedSessionId,
  };
}

/// An edit of an optional setting. Null is a value of its own here: it returns
/// the setting to its default, which leaving the field out would not.
@immutable
sealed class Change<T extends Object> {
  const Change();

  JsonMap entry(String key);
}

/// Leaves the setting alone.
final class Keep<T extends Object> extends Change<T> {
  const Keep();

  @override
  JsonMap entry(String key) => const {};
}

/// Sets the setting to [value], or back to its default with null.
final class SetTo<T extends Object> extends Change<T> {
  const SetTo(this.value);

  final T? value;

  @override
  JsonMap entry(String key) => {key: value};
}
