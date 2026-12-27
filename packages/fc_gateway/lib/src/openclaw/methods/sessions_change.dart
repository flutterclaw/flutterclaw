import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../auth/scopes.dart';
import '../encode/sessions.dart';
import '../wire/errors.dart';
import '../wire/hub.dart';
import '../wire/params.dart';
import '../wire/run_relay.dart';
import '../wire/session_book.dart';
import 'attachments_input.dart';
import 'chat_send.dart';
import 'method_table.dart';
import 'model_input.dart';
import 'run_control.dart';

/// Adds the methods that start, change and remove conversations.
void registerSessionChanges(
  MethodTable table,
  OpenClawHub hub,
  ChatSender sender,
) {
  final sessions = _SessionChanges(hub, sender);
  table
    ..add('sessions.create', sessions.create, scope: Scope.sessionsWrite)
    ..add('sessions.send', sessions.send, scope: Scope.sessionsWrite)
    ..add('sessions.abort', sessions.abort, scope: Scope.sessionsWrite)
    ..add('sessions.patch', sessions.patch, scope: Scope.sessionsWrite)
    ..add('sessions.fork', sessions.fork, scope: Scope.sessionsWrite)
    ..add('sessions.rewind', sessions.rewind, scope: Scope.admin)
    ..add('sessions.reset', sessions.reset, scope: Scope.admin)
    ..add('sessions.delete', sessions.delete, scope: Scope.write)
    ..add('sessions.compact', sessions.compact, scope: Scope.admin);
}

final class _SessionChanges {
  const _SessionChanges(this._hub, this._sender);

  final OpenClawHub _hub;
  final ChatSender _sender;

  RunRelay get _relay => _hub.relay;

  ClawRuntime get _runtime => _hub.context.runtime;

  SessionTarget _target(Params params, {String field = 'key'}) => _relay.book
      .target(params.requireStr(field), agentId: params.str('agentId', min: 1));

  Future<MutationReceipt> _change(
    MethodCall call,
    SessionRecord session,
    SessionChange change,
  ) => _runtime.sessions.mutate(
    SessionMutation(
      sessionId: session.id,
      requestId: newUuid(),
      change: change,
      expectedGeneration: change.needsGeneration ? session.generation : null,
    ),
    by: call.principal,
  );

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

  JsonMap _changed(SessionTarget target, SessionRecord session) => {
    'ok': true,
    'key': target.key,
    'entry': _relay.rows.entry(session),
    'resolved': _relay.rows.resolved(session),
  };

  // ---------------------------------------------------------------------------
  // Starting

  /// Where and with what an agent works is chosen on the phone.
  static const List<String> _notOnCreate = [
    'incognito',
    'execNode',
    'toolOverrides',
    'cwd',
    'worktree',
    'worktreeSource',
    'worktreeName',
    'worktreeBaseRef',
    'repository',
    'deviceFolder',
    'projectId',
    'projectGitUrl',
    'catalogId',
    'agentRuntime',
    'permissionMode',
  ];

  Future<JsonMap> create(MethodCall call) async {
    final params = call.params;
    refuseFields(params, _notOnCreate);
    final parent = _parentOf(params);
    final agentId =
        params.str('agentId', min: 1) ??
        parent?.agentId ??
        _runtime.agents.defaultAgent.id;
    final requested = params.str('key', min: 1);
    final requestId = params.str('idempotencyKey', min: 1) ?? newUuid();
    final wanted = _relay.book.target(
      requested ?? 'dashboard:${_keyFor(call.principal.id, requestId)}',
      agentId: requested == null ? agentId : params.str('agentId', min: 1),
    );
    final info = _relay.rows.defaultModelOf(wanted.agentId);
    final model = readModel(_runtime, params.str('model', min: 1));
    final thinking = params.str('thinkingLevel', min: 1);
    final effort = thinking == null
        ? null
        : readThinking(
            thinking,
            model == null ? info : _runtime.models.info(model),
          );
    final text = params.str('message') ?? params.str('task') ?? '';
    final files = readAttachments(params);
    final label = params.str('label', min: 1, max: 512)?.trim();

    var session = wanted.record;
    if (session == null && parent?.record != null && params.flag('fork')) {
      session = await _branch(call, parent!.existing, title: label);
    } else {
      session ??= await _runtime.sessions.create(
        NewSession(
          requestId: requestId,
          agentId: wanted.agentId,
          key: wanted.key,
          title: label,
          model: model,
          effort: effort,
        ),
        by: call.principal,
      );
    }
    final target = _relay.book.targetOf(session);
    final starts = text.trim().isNotEmpty || files.isNotEmpty;
    final receipt = starts
        ? await _sender.send(
            call,
            target,
            text: text,
            runId: requestId,
            files: files,
          )
        : null;
    final now = _runtime.sessions.find(session.id) ?? session;
    return {
      ..._changed(target, now),
      'sessionId': now.id,
      'runStarted': starts,
      'publicRead': false,
      ...?receipt?.answer,
    };
  }

  /// The same for a repeated request, so that it finds the session it created.
  static String _keyFor(String principalId, String requestId) {
    final hash = sha256.convert(utf8.encode('$principalId $requestId'));
    return '$hash'.substring(0, 32);
  }

  SessionTarget? _parentOf(Params params) {
    final key = params.str('parentSessionKey', min: 1);
    if (key == null) {
      if (params.flag('fork')) {
        throw const OpenClawError.invalid('fork requires parentSessionKey');
      }
      return null;
    }
    final parent = _relay.book.target(key);
    if (params.flag('fork')) parent.existing;
    return parent;
  }

  Future<SessionRecord> _branch(
    MethodCall call,
    SessionRecord from, {
    String? title,
    int? through,
  }) async {
    final receipt = await _change(
      call,
      from,
      BranchSession(title: title, throughMessageId: through),
    );
    final created = switch (receipt.targetSessionId) {
      final id? => _runtime.sessions.find(id),
      null => null,
    };
    return created ??
        (throw const OpenClawError.unavailable('The session was not copied.'));
  }

  Future<JsonMap> send(MethodCall call) async {
    final params = call.params..require(const ['message']);
    final target = _target(params);
    target.existing;
    final receipt = await _sender.send(
      call,
      target,
      text: params.str('message')!,
      runId: params.str('idempotencyKey', min: 1) ?? newUuid(),
      files: readAttachments(params),
      options: SendOptions(
        effort: ThinkingLevels.tryParse(params.str('thinking') ?? ''),
      ),
    );
    return receipt.answer;
  }

  /// Stops a run by its id alone, or whatever goes on in a conversation.
  Future<JsonMap> abort(MethodCall call) async {
    final params = call.params;
    final runId = params.str('runId', min: 1);
    final SessionRecord? session;
    if (params.has('key') || runId == null) {
      session = _target(params).record;
    } else {
      final id =
          _relay.liveRun(runId)?.sessionId ??
          _relay.runs.find(runId)?.sessionId;
      session = id == null ? null : _runtime.sessions.find(id);
    }
    final stopped = session == null
        ? const <String>[]
        : await stopRuns(_hub, session, runId: runId);
    return {
      'ok': true,
      'abortedRunId': stopped.firstOrNull,
      'status': stopped.isEmpty ? 'no-active-run' : 'aborted',
    };
  }

  // ---------------------------------------------------------------------------
  // Changing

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
    final target = _target(params);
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
    await _change(call, session, listing);
    for (final change in settings) {
      await _change(call, _runtime.sessions.find(session.id)!, change);
    }
    return {
      ..._changed(target, _runtime.sessions.find(session.id)!),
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
    final target = _target(params);
    final session = target.record;
    if (session == null) {
      return _changed(
        target,
        await _relay.book.open(target, by: call.principal),
      );
    }
    _expect(params, session, target.key, 'reset');
    await _stop(session);
    final receipt = await _change(
      call,
      _runtime.sessions.find(session.id) ?? session,
      const ResetSession(),
    );
    final next = _runtime.sessions.find(receipt.targetSessionId ?? session.id);
    return _changed(target, next ?? session);
  }

  Future<JsonMap> delete(MethodCall call) async {
    final params = call.params;
    // Only what was put away already may go without administering.
    final archivedOnly = params.flag('archivedOnly');
    if (!archivedOnly) call.needs(Scope.admin);
    final target = _target(params);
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
      await _change(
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
    final target = _target(params);
    final session = target.record;
    final receipt = session == null || session.messageCount == 0
        ? null
        : await _change(call, session, const CompactSession());
    final isDone = receipt?.status == MutationStatus.applied;
    return {
      'ok': true,
      'key': target.key,
      'compacted': isDone,
      if (!isDone)
        'reason': receipt == null
            ? 'No chat history to compact.'
            : 'Nothing to compact.',
    };
  }

  // ---------------------------------------------------------------------------
  // Going back

  Future<JsonMap> rewind(MethodCall call) async {
    final (_, session, message) = _userMessage(call.params);
    await _change(call, session, RewindSession(message.id));
    return {'editorText': _relay.scrub(message.displayText ?? message.text)};
  }

  /// Copies what came before a message, which the user then writes anew.
  Future<JsonMap> fork(MethodCall call) async {
    final (target, session, message) = _userMessage(call.params);
    final before = _runtime.sessions
        .messages(session.id, MessageQuery(beforeId: message.id, limit: 1))
        .messages
        .lastOrNull;
    final SessionRecord copy;
    if (before == null) {
      copy = await _runtime.sessions.create(
        NewSession(
          requestId: newUuid(),
          agentId: target.agentId,
          key: 'agent:${target.agentId}:dashboard:${newUuid()}',
          model: session.model,
          effort: session.effort,
        ),
        by: call.principal,
      );
    } else {
      copy = await _branch(call, session, through: before.id);
    }
    return {
      'sessionKey': _relay.book.keyOf(copy),
      'editorText': _relay.scrub(message.displayText ?? message.text),
    };
  }

  (SessionTarget, SessionRecord, MessageRecord) _userMessage(Params params) {
    params.require(const ['sessionKey', 'entryId']);
    final target = _target(params, field: 'sessionKey');
    final session = target.existing;
    final id = int.tryParse(params.requireStr('entryId'));
    final message = id == null
        ? null
        : _runtime.sessions.message(session.id, id);
    if (message == null || message.role != 'user' || !message.isActive) {
      throw const OpenClawError.invalid(
        'entryId must be a user message of the active branch',
      );
    }
    return (target, session, message);
  }
}
