import 'package:fc_core/fc_core.dart';

import '../json_fields.dart';
import 'admission.dart';
import 'message.dart';
import 'prompt_card.dart';
import 'session_info.dart';

/// A session in a list, from `session.list` or from REST.
final class HermesSessionRow {
  const HermesSessionRow({
    required this.id,
    this.title,
    this.preview,
    this.source,
    this.model,
    this.profile,
    this.startedAt,
    this.lastActiveAt,
    this.messageCount = 0,
    this.isRunning = false,
    this.isPinned = false,
    this.isArchived = false,
    this.isHidden = false,
    this.isUnread = false,
    this.failedAt,
    this.workspace,
    this.gitBranch,
    this.raw = const {},
  });

  factory HermesSessionRow.fromJson(JsonMap json) => HermesSessionRow(
    id: json.text('id') ?? json.requireStr('session_id'),
    title: json.text('title'),
    preview: json.text('last_reply') ?? json.text('preview'),
    source: json.text('source'),
    model: json.text('model'),
    profile: json.text('profile_name') ?? json.text('profile'),
    startedAt: json.epoch('started_at'),
    lastActiveAt:
        json.epoch('last_active_at') ??
        json.epoch('last_activity_at') ??
        json.epoch('last_active') ??
        json.epoch('started_at'),
    messageCount: json.integer('message_count') ?? 0,
    // The first is the surest: a process that died in a turn leaves its clock.
    isRunning:
        json.boolean('is_running') ??
        (json.flag('running') ||
            _runningStatus.contains(json.str('status')) ||
            json.number('turn_started_at') != null),
    isPinned: _bit(json, 'pinned'),
    isArchived: _bit(json, 'archived'),
    isHidden: _bit(json, 'hidden'),
    isUnread: _bit(json, 'unread'),
    failedAt: json.epoch('last_turn_failed_at'),
    workspace: json.text('workspace') ?? json.text('cwd'),
    gitBranch: json.text('git_branch'),
    raw: json,
  );

  final String id;
  final String? title;
  final String? preview;

  /// Where the chat began: `gui`, `cli`, `telegram`, `cron`, …
  final String? source;
  final String? model;
  final String? profile;
  final DateTime? startedAt;
  final DateTime? lastActiveAt;
  final int messageCount;
  final bool isRunning;
  final bool isPinned;
  final bool isArchived;
  final bool isHidden;
  final bool isUnread;

  /// When the last turn ended in a failure. Only the gateway of FlutterClaw
  /// says this.
  final DateTime? failedAt;
  final String? workspace;
  final String? gitBranch;
  final JsonMap raw;

  /// Older servers distinguish a turn that waits for the user.
  static const Set<String> _runningStatus = {'running', 'working', 'waiting'};

  /// REST rows carry database integers where the gateway sends booleans.
  static bool _bit(JsonMap json, String key) =>
      json.flag(key) || json.integer(key) == 1;
}

/// The complete state of a session at one position of its event stream.
final class HermesSnapshot {
  const HermesSnapshot({
    required this.sessionId,
    required this.liveId,
    this.messages = const [],
    this.hasMessages = true,
    this.messageCount = 0,
    this.isRunning = false,
    this.turnStartedAt,
    this.authorityEpoch,
    this.replayEpoch,
    this.lastSequence,
    this.subscriptionId,
    this.revision,
    this.executionGeneration,
    this.pending = const [],
    this.queueHeld = false,
    this.prompts = const [],
    this.openRequests = const [],
    this.todos,
    this.inflightText,
    this.waitNotice,
    this.info = const HermesSessionInfo(),
    this.raw = const {},
  });

  /// [sessionId] is the durable id the caller knows; on the older protocol the
  /// answer carries another id for the live connection.
  factory HermesSnapshot.fromJson(JsonMap json, {String? sessionId}) {
    final liveId = json.requireStr('session_id');
    final id =
        json.text('stored_session_id') ??
        json.text('session_key') ??
        sessionId ??
        liveId;
    final display = json.objects('display_messages');
    final inflight = json.object('inflight');
    final info = json.object('info') ?? const {};
    return HermesSnapshot(
      sessionId: id,
      liveId: liveId,
      messages: [
        for (final row in display.isEmpty ? json.objects('messages') : display)
          HermesMessage.fromJson(row),
      ],
      hasMessages: !json.flag('messages_omitted') && json['messages'] is List,
      messageCount: json.integer('message_count') ?? 0,
      isRunning: json.flag('running'),
      turnStartedAt: json.epoch('turn_started_at'),
      authorityEpoch: json.integer('authority_epoch'),
      replayEpoch: json.text('replay_epoch'),
      lastSequence: json.integer('last_sequence'),
      subscriptionId: json.text('subscription_id'),
      revision: json.integer('revision'),
      executionGeneration: json.integer('execution_generation'),
      pending: [
        for (final item in json.objects('pending'))
          if (item.str('admission_id') != null) HermesAdmission.fromJson(item),
      ],
      queueHeld: json.flag('queue_held'),
      prompts: [
        for (final item in json.objects('prompts'))
          ?HermesPrompt.fromEventPayload(item, sessionId: id),
      ],
      openRequests: json.objects('open_requests'),
      todos: json.object('todo_state')?.objects('todos'),
      inflightText: inflight?.str('assistant') ?? inflight?.str('text'),
      waitNotice: json.containsKey('wait_notice')
          ? json.str('wait_notice') ?? ''
          : null,
      info: HermesSessionInfo.fromJson(info),
      raw: json,
    );
  }

  final String sessionId;

  /// The id used in frames of this connection. The connection translates it,
  /// so callers only need [sessionId].
  final String liveId;

  /// Oldest first; empty if [hasMessages] is false.
  final List<HermesMessage> messages;
  final bool hasMessages;
  final int messageCount;
  final bool isRunning;
  final DateTime? turnStartedAt;
  final int? authorityEpoch;

  /// Numbering that [lastSequence] belongs to.
  final String? replayEpoch;

  /// The last event already contained in this snapshot.
  final int? lastSequence;
  final String? subscriptionId;
  final int? revision;
  final int? executionGeneration;
  final List<HermesAdmission> pending;

  /// The queue waits for the user after an interruption.
  final bool queueHeld;
  final List<HermesPrompt> prompts;

  /// Requests on the socket that still wait for an answer, undecoded.
  final List<JsonMap> openRequests;
  final List<JsonMap>? todos;

  /// Text of the running answer so far, on the older protocol.
  final String? inflightText;

  /// The newest line of the running turn, as `ThinkingEvent` has it. Empty when
  /// there is none, null when the server does not say it.
  final String? waitNotice;
  final HermesSessionInfo info;
  final JsonMap raw;
}

/// The result of changing a session.
final class HermesMutation {
  const HermesMutation({
    required this.sessionId,
    required this.operation,
    this.revision,
    this.executionGeneration,
    this.branchedSessionId,
    this.status,
    this.confirmation,
    this.confirmToken,
    this.raw = const {},
  });

  factory HermesMutation.fromJson(JsonMap json, {String? operation}) =>
      HermesMutation(
        sessionId: json.str('session_id') ?? '',
        operation: json.str('operation') ?? operation ?? '',
        revision: json.integer('revision'),
        executionGeneration: json.integer('execution_generation'),
        branchedSessionId: json.text('branched_session_id'),
        status: json.text('status'),
        confirmation: json.str('status') == 'confirmation_required'
            ? json.str('confirm_message') ?? ''
            : null,
        confirmToken: json['confirm'],
        raw: json,
      );

  final String sessionId;
  final String operation;
  final int? revision;
  final int? executionGeneration;

  /// The new session, after a branch.
  final String? branchedSessionId;

  /// `noop`, `deferred` or another remark; null for an ordinary change.
  final String? status;

  /// Set if nothing was changed yet because the user must agree to this
  /// first. Repeat the change with [confirmToken].
  final String? confirmation;
  final Object? confirmToken;
  final JsonMap raw;
}
