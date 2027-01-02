import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../auth/scopes.dart';
import '../wire/errors.dart';
import '../wire/hub.dart';
import '../wire/params.dart';
import '../wire/run_relay.dart';
import '../wire/session_book.dart';
import 'method_table.dart';
import 'model_input.dart';
import 'session_calls.dart';

/// Adds the methods that change and remove conversations.
void registerSessionChanges(MethodTable table, OpenClawHub hub) {
  final sessions = _SessionChanges(hub);
  table
    ..add('sessions.patch', sessions.patch, scope: Scope.sessionsWrite)
    ..add('sessions.rewind', sessions.rewind, scope: Scope.admin)
    ..add('sessions.reset', sessions.reset, scope: Scope.admin)
    ..add('sessions.delete', sessions.delete, scope: Scope.write)
    ..add('sessions.compact', sessions.compact, scope: Scope.admin);
}

final class _SessionChanges {
  _SessionChanges(this._hub) : _calls = SessionCalls(_hub);

  final OpenClawHub _hub;
  final SessionCalls _calls;

  RunRelay get _relay => _hub.relay;

  ClawRuntime get _runtime => _hub.context.runtime;

  /// Refuses a change that was meant for the conversation before a reset.
  static void _expect(
    Params params,
    SessionRecord session,
    String key,
    String what,
  ) {
    if (params.isNull('expectedSessionId')) return;
    final wanted = params.str('expectedSessionId', min: 1);
    if (wanted == null || wanted == session.id) return;
    throw OpenClawError.invalid(
      'Session $key changed before $what. Retry.',
      details: const {'reason': 'session-changed'},
    );
  }

  /// Settings of the reference that have no counterpart here. Clearing one is
  /// fine, as it is not set.
  static const List<String> _notOnPatch = [
    'autoLabel',
    'icon',
    'color',
    'category',
    'boardFace',
    'boardPresentation',
    'statusNote',
    'attention',
    'sidebarRoot',
    'sidebarParentKey',
    'snoozedUntil',
    'contextWindow',
    'cyberAccessProgram',
    'fastMode',
    'toolOverrides',
    'verboseLevel',
    'traceLevel',
    'reasoningLevel',
    'responseUsage',
    'elevatedLevel',
    'execHost',
    'execNode',
    'permissionMode',
    'communication',
    'sandboxMode',
    'nativeRuntimeConsent',
    'agentRuntime',
    'sendPolicy',
    'groupActivation',
  ];

  Future<JsonMap> patch(MethodCall call) async {
    final params = call.params;
    final target = _calls.targetOf(params);
    if (params.raw('execSecurity') != null || params.raw('execAsk') != null) {
      throw const OpenClawError.invalid(
        'execSecurity/execAsk are retired; set permissionMode '
        '(read-only|guarded|workspace|full) instead, or use /exec for this '
        'run only.',
      );
    }
    refuseFields(params, _notOnPatch);
    final archived = params.boolean('archived');
    if (archived != null && !params.has('expectedSessionId')) {
      throw OpenClawError.invalid(
        'expectedSessionId required for session lifecycle patch: ${target.key}',
      );
    }
    final listing = ChangeListing(
      title: params.isNull('label')
          ? ''
          : params.str('label', min: 1, max: 512),
      isPinned: params.boolean('pinned'),
      isArchived: archived,
      isUnread: params.boolean('unread'),
    );
    final settings = _settings(params, target);
    // Every value is known to be good before the first one is changed.
    final session = await _relay.book.open(target, by: call.principal);
    _expect(params, session, target.key, 'patch');
    await _calls.change(call, session, listing);
    for (final change in settings) {
      await _calls.change(call, _runtime.sessions.find(session.id)!, change);
    }
    return {
      ..._calls.changed(target, _runtime.sessions.find(session.id)!),
      'path': 'sessions',
    };
  }

  List<SessionChange> _settings(Params params, SessionTarget target) {
    final record = target.record;
    final model = params.isNull('model')
        ? null
        : readModel(_runtime, params.str('model', min: 1));
    final ModelInfo? info;
    if (model != null) {
      info = _runtime.models.info(model);
    } else if (record == null || params.isNull('model')) {
      info = _relay.rows.defaultModelOf(target.agentId);
    } else {
      info = _relay.rows.modelOf(record);
    }
    final thinking = params.isNull('thinkingLevel')
        ? null
        : params.str('thinkingLevel', min: 1);
    final effort = thinking == null ? null : readThinking(thinking, info);
    return [
      // The effort stays, unless the same request changes it.
      if (params.has('model')) ChangeModel(model, effort: record?.effort),
      if (params.has('thinkingLevel')) ChangeEffort(effort),
    ];
  }

  Future<JsonMap> reset(MethodCall call) async {
    final params = call.params..oneOf('reason', const ['new', 'reset']);
    final target = _calls.targetOf(params);
    final session = target.record;
    if (session == null) {
      return _calls.changed(
        target,
        await _relay.book.open(target, by: call.principal),
      );
    }
    _expect(params, session, target.key, 'reset');
    await _stop(session);
    final receipt = await _calls.change(
      call,
      _runtime.sessions.find(session.id) ?? session,
      const ResetSession(),
    );
    final next = _runtime.sessions.find(receipt.targetSessionId ?? session.id);
    // To these clients it is the same chat, only empty, so it keeps the name
    // that somebody gave it.
    if (next != null && !session.titleIsAutomatic) {
      if (session.title case final title?) {
        await _calls.change(call, next, ChangeListing(title: title));
      }
    }
    return _calls.changed(
      target,
      _runtime.sessions.find(next?.id ?? session.id) ?? session,
    );
  }

  Future<JsonMap> delete(MethodCall call) async {
    final params = call.params;
    // Only what was put away already may go without administering.
    final archivedOnly = params.flag('archivedOnly');
    if (!archivedOnly) call.needs(Scope.admin);
    final target = _calls.targetOf(params);
    if (target.isMain) {
      throw OpenClawError.invalid(
        'Cannot delete the main session (${target.key}).',
      );
    }
    final session = target.record;
    if (session != null) {
      _expect(params, session, target.key, 'deletion');
      if (archivedOnly && !session.isArchived) {
        throw OpenClawError.invalid('Session ${target.key} is not archived.');
      }
      await _stop(session);
      await _calls.change(
        call,
        _runtime.sessions.find(session.id) ?? session,
        const DeleteSession(),
      );
    }
    return {
      'ok': true,
      'key': target.key,
      'deleted': session != null,
      'archived': const <String>[],
    };
  }

  /// Ends what goes on, because the conversation is about to go.
  Future<void> _stop(SessionRecord session) async {
    if (session.isRunning) {
      await _runtime.prompts.interrupt(session.id, holdQueue: false);
    }
  }

  Future<JsonMap> compact(MethodCall call) async {
    final params = call.params;
    if (params.has('maxLines')) {
      throw const OpenClawError.invalid('maxLines is not supported');
    }
    final target = _calls.targetOf(params);
    final session = target.record;
    final receipt = session == null || session.messageCount == 0
        ? null
        : await _calls.change(call, session, const CompactSession());
    final isDone = receipt?.status == MutationStatus.applied;
    final failure = receipt?.failure;
    return {
      'ok': failure == null,
      'key': target.key,
      'compacted': isDone,
      if (!isDone)
        'reason': switch (receipt) {
          null => 'No chat history to compact.',
          _ when failure != null => summaryTrouble(failure, const Phrases()),
          _ => 'Nothing to compact.',
        },
    };
  }

  Future<JsonMap> rewind(MethodCall call) async {
    final (_, session, message) = _calls.userMessage(call.params);
    await _calls.change(call, session, RewindSession(message.id));
    return {'editorText': _relay.scrub(message.displayText ?? message.text)};
  }
}
