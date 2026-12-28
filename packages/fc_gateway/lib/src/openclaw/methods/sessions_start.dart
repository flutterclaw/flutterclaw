import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';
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
import 'session_calls.dart';

/// Adds the methods that start conversations and runs in them, and stop those.
void registerSessionStarts(
  MethodTable table,
  OpenClawHub hub,
  ChatSender sender,
) {
  final sessions = _SessionStarts(hub, sender);
  table
    ..add('sessions.create', sessions.create, scope: Scope.sessionsWrite)
    ..add('sessions.send', sessions.send, scope: Scope.sessionsWrite)
    ..add('sessions.abort', sessions.abort, scope: Scope.sessionsWrite)
    ..add('sessions.forceKill', sessions.forceKill, scope: Scope.admin)
    ..add('sessions.fork', sessions.fork, scope: Scope.sessionsWrite);
}

final class _SessionStarts {
  _SessionStarts(this._hub, this._sender) : _calls = SessionCalls(_hub);

  final OpenClawHub _hub;
  final ChatSender _sender;
  final SessionCalls _calls;

  RunRelay get _relay => _hub.relay;

  ClawRuntime get _runtime => _hub.context.runtime;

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
      ..._calls.changed(target, now),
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
    final receipt = await _calls.change(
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
    final target = _calls.targetOf(params);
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
      session = _calls.targetOf(params).record;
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

  /// `openclaw sessions force-kill`: like [abort], and nothing that waits is
  /// left, whoever sent it. A turn takes its subagents along.
  Future<JsonMap> forceKill(MethodCall call) async {
    final target = _calls.targetOf(call.params);
    final session = target.record;
    final helpers = session == null ? 0 : _workingSubagents(session.id);
    final isRunning =
        session != null &&
        _runtime.sessions
            .snapshot(session.id, messageLimit: 0)
            .pending
            .any((admission) => admission.status == AdmissionStatus.started);
    final stopped = session == null
        ? const <String>[]
        : await stopRuns(_hub, session, withOthers: true);
    if (stopped.isEmpty) {
      throw OpenClawError.invalid(
        'No session ${target.key} is running on this Gateway.',
      );
    }
    final turns = isRunning ? 1 : 0;
    return {
      'ok': true,
      'found': true,
      'sessionKey': target.key,
      'subagentsSignalled': helpers,
      'subagentsPending': 0,
      'turnsSignalled': turns,
      'turnsFinishing': 0,
      'turnsReleasing': 0,
      'runsStopped': stopped.length,
      'queuedCancelled': stopped.length - turns,
      'resultsPending': 0,
      'failures': const <String>[],
    };
  }

  int _workingSubagents(String sessionId) => _runtime.sessions.active
      .where((session) => session.parentId == sessionId)
      .where((session) => session.source == SessionSource.subagent)
      .length;

  /// Copies what came before a message, which the user then writes anew.
  Future<JsonMap> fork(MethodCall call) async {
    final (target, session, message) = _calls.userMessage(call.params);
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
}
