import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../wire/session_book.dart';
import 'messages.dart';

/// Names of reasoning efforts in this protocol.
abstract final class ThinkingLevels {
  static const String off = 'off';

  static String nameOf(ReasoningEffort? effort) =>
      effort == null || effort == ReasoningEffort.none ? off : effort.name;

  static ReasoningEffort? tryParse(String name) {
    final word = name.trim().toLowerCase();
    if (word == off) return ReasoningEffort.none;
    for (final effort in ReasoningEffort.values) {
      if (effort != ReasoningEffort.none && effort.name == word) return effort;
    }
    return null;
  }

  /// What a model accepts. All of them can be told not to think.
  static List<String> of(ModelInfo? model) => [
    off,
    for (final effort in model?.efforts ?? const <ReasoningEffort>[])
      if (effort != ReasoningEffort.none) effort.name,
  ];

  static JsonMap describe(ModelInfo? model, ReasoningEffort? byDefault) {
    final names = of(model);
    return {
      'thinkingLevels': [
        for (final name in names) {'id': name, 'label': name},
      ],
      'thinkingOptions': names,
      'thinkingDefault': nameOf(byDefault),
    };
  }
}

/// Conversations as clients list them.
final class SessionRows {
  SessionRows(this._runtime, this._book, this._scrub);

  final ClawRuntime _runtime;
  final SessionBook _book;
  final Scrub _scrub;

  AgentProfile _agent(String id) =>
      _runtime.agents.find(id) ?? _runtime.agents.defaultAgent;

  ModelInfo? modelOf(SessionRecord session) =>
      _info(session.model ?? _runtime.models.modelOf(_agent(session.agentId)));

  ModelInfo? defaultModelOf(String agentId) =>
      _info(_runtime.models.modelOf(_agent(agentId)));

  ModelInfo? _info(ModelRef? ref) =>
      ref == null ? null : _runtime.models.info(ref);

  /// Ids of the runs that go on or wait in [session].
  List<String> activeRuns(SessionRecord session) => session.isRunning
      ? [
          for (final admission
              in _runtime.sessions
                  .snapshot(session.id, messageLimit: 0)
                  .pending)
            if (admission.status == AdmissionStatus.started)
              admission.submissionId,
        ]
      : const [];

  JsonMap defaults(String agentId) {
    final model = defaultModelOf(agentId);
    return {
      'modelProvider': model?.ref.provider,
      'model': model?.ref.model,
      'contextTokens': model?.contextWindow,
      ...ThinkingLevels.describe(model, _agent(agentId).effort),
    };
  }

  /// The state of a session nobody has written in yet.
  JsonMap emptyRow(SessionTarget target) => {
    'key': target.key,
    'kind': 'direct',
    'classification': target.isMain ? 'main' : 'direct',
    'agentId': target.agentId,
    'isMain': target.isMain,
    'updatedAt': null,
    'archived': false,
    'pinned': false,
    'unread': false,
    'hasMessages': false,
    'hasActiveRun': false,
    'activeRunIds': const <String>[],
    ..._modelFields(
      defaultModelOf(target.agentId),
      _agent(target.agentId).effort,
      null,
    ),
  };

  JsonMap row(SessionRecord session) {
    final target = _book.targetOf(session);
    final model = modelOf(session);
    final isGroup = isGroupChat(session);
    final channel = channelOf(session);
    final running = activeRuns(session);
    final activity = session.lastActivityAt.millisecondsSinceEpoch;
    final title = session.title;
    return {
      'key': target.key,
      'sessionId': session.id,
      'kind': isGroup ? 'group' : 'direct',
      'chatType': isGroup ? 'group' : 'direct',
      'classification': target.isMain
          ? 'main'
          : isGroup
          ? 'group'
          : 'direct',
      'agentId': session.agentId,
      'isMain': target.isMain,
      if (title != null && !session.titleIsAutomatic) 'label': title,
      'displayName': ?(title ?? session.contactName),
      'derivedTitle': ?(title ?? _shortPreview(session)),
      if (session.preview.isNotEmpty)
        'lastMessagePreview': _scrub(session.preview),
      'channel': ?channel,
      'createdAt': session.startedAt.millisecondsSinceEpoch,
      'updatedAt': activity,
      'lastInteractionAt': activity,
      'lastActivityAt': activity,
      'archived': session.isArchived,
      'pinned': session.isPinned,
      'unread': session.isUnread,
      'hasMessages': session.messageCount > 0,
      'hasActiveRun': session.isRunning,
      'activeRunIds': running,
      'status': session.isRunning
          ? 'running'
          : session.failedAt != null
          ? 'failed'
          : 'done',
      'endedAt': ?session.failedAt?.millisecondsSinceEpoch,
      'startedAt': ?session.turnStartedAt?.millisecondsSinceEpoch,
      'inputTokens': session.usage.contextTokens,
      'outputTokens': session.usage.output,
      'totalTokens': session.contextTokens,
      'totalTokensFresh': session.contextTokens > 0,
      'estimatedCostUsd': ?session.costUsd,
      ..._modelFields(
        model,
        session.effort ?? _agent(session.agentId).effort,
        session.model == null ? null : 'user',
      ),
    };
  }

  static JsonMap _modelFields(
    ModelInfo? model,
    ReasoningEffort? effort,
    String? overriddenBy,
  ) => {
    'modelProvider': model?.ref.provider,
    'model': model?.ref.model,
    'modelOverrideSource': overriddenBy,
    'contextTokens': model?.contextWindow,
    'thinkingLevel': ThinkingLevels.nameOf(effort),
    ...ThinkingLevels.describe(model, null),
    // The thinking is always sent. Without this the Control UI hides it, also
    // from somebody who has switched it on there.
    'reasoningDefault': 'on',
    // Whoever writes while a run goes on is heard after it.
    'effectiveQueueMode': 'followup',
  };

  /// What changing a session answers with, at [nowMs].
  JsonMap entry(SessionRecord session, {required int nowMs}) => {
    'sessionId': session.id,
    'updatedAt': session.lastActivityAt.millisecondsSinceEpoch,
    'createdAt': session.startedAt.millisecondsSinceEpoch,
    if (session.title != null && !session.titleIsAutomatic)
      'label': session.title,
    'chatType': isGroupChat(session) ? 'group' : 'direct',
    if (session.effort case final effort?)
      'thinkingLevel': ThinkingLevels.nameOf(effort),
    'providerOverride': ?session.model?.provider,
    'modelOverride': ?session.model?.model,
    // `openclaw sessions archive` takes the time for the proof that it worked.
    // The phone does not keep it, so it is that of the change.
    if (session.isArchived) ...{'archived': true, 'archivedAt': nowMs},
    if (session.isPinned) ...{'pinned': true, 'pinnedAt': nowMs},
    'totalTokens': session.contextTokens,
    'totalTokensFresh': session.contextTokens > 0,
  };

  /// The settings that apply to [session] in the end.
  JsonMap resolved(SessionRecord session) {
    final model = modelOf(session);
    return {
      'modelProvider': model?.ref.provider,
      'model': model?.ref.model,
      'thinkingLevel': ThinkingLevels.nameOf(
        session.effort ?? _agent(session.agentId).effort,
      ),
      'thinkingLevels': ThinkingLevels.describe(model, null)['thinkingLevels'],
    };
  }

  String? _shortPreview(SessionRecord session) =>
      session.preview.isEmpty ? null : _scrub(session.preview);

  static bool isGroupChat(SessionRecord session) =>
      const {'group', 'supergroup', 'channel'}.contains(session.chatType);

  /// The messaging channel of a chat, or null for one of an app.
  static String? channelOf(SessionRecord session) =>
      session.chatId == null ? null : session.source;
}
