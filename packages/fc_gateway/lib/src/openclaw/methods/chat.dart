import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../auth/scopes.dart';
import '../encode/messages.dart';
import '../encode/sessions.dart';
import '../wire/errors.dart';
import '../wire/hub.dart';
import '../wire/params.dart';
import '../wire/session_book.dart';
import '../wire/session_keys.dart';
import 'attachments_input.dart';
import 'catalog_models.dart';
import 'catalog_skills.dart';
import 'chat_history.dart';
import 'chat_send.dart';
import 'method_table.dart';
import 'run_control.dart';

/// Adds `chat.*`.
void registerChat(MethodTable table, OpenClawHub hub, ChatSender sender) {
  final chat = _Chat(hub, sender);
  table
    ..add('chat.history', chat.history, scope: Scope.sessionsRead)
    ..add('chat.startup', chat.startup, scope: Scope.sessionsRead)
    ..add('chat.metadata', chat.metadata, scope: Scope.sessionsRead)
    ..add('chat.message.get', chat.message, scope: Scope.sessionsRead)
    ..add('chat.send', chat.send, scope: Scope.sessionsWrite)
    ..add('chat.abort', chat.abort, scope: Scope.sessionsWrite)
    ..add('chat.inject', chat.inject, scope: Scope.admin, isAdvertised: false)
    ..announceEvents(const ['chat', 'agent'])
    // What `_expectations` checks.
    ..announceCapabilities(const [
      'chat.send.requireIdle',
      'chat-send-routing-contract',
    ]);
}

/// The chat of a request that names it with `sessionKey`.
SessionTarget chatOf(OpenClawHub hub, Params params) {
  if (!params.has('sessionKey')) {
    // The reference looks for the chat before it reads the rest.
    params.require(const ['sessionKey']);
  }
  return hub.relay.book.target(
    params.requireStr('sessionKey'),
    agentId: params.str('agentId', min: 1),
  );
}

final class _Chat {
  _Chat(this._hub, this._sender) : _history = ChatHistory(_hub);

  final OpenClawHub _hub;
  final ChatSender _sender;
  final ChatHistory _history;

  ClawRuntime get _runtime => _hub.context.runtime;

  JsonMap history(MethodCall call) => _history.page(
    call.params,
    chatOf(_hub, call.params),
    rawKey: call.params.requireStr('sessionKey'),
  );

  /// What a chat page needs, in one answer.
  Future<JsonMap> startup(MethodCall call) async {
    final target = chatOf(_hub, call.params);
    final metadata = await _metadata(call, target.agentId);
    _hub.relay.transcripts.open(call.from, target);
    // Read last, so that nothing happens between it and the first event.
    return {
      ...history(call),
      'metadata': {'commands': metadata['commands']},
    };
  }

  Future<JsonMap> metadata(MethodCall call) {
    final params = call.params;
    if (params.has('sessionKey')) {
      return _metadata(call, chatOf(_hub, params).agentId);
    }
    final named = params.str('agentId', min: 1);
    final agent = named == null
        ? _runtime.agents.defaultAgent
        : agentCalled(_runtime, named);
    if (agent == null) {
      throw OpenClawError.invalid('Unknown agent id "$named"');
    }
    return _metadata(call, agent.id);
  }

  Future<JsonMap> _metadata(MethodCall call, String agentId) async => {
    'models': await modelRows(_runtime),
    'commands': [
      for (final command in _runtime.commands.commandsFor(
        call.principal,
        agentId: agentId,
      ))
        if (command.surfaces.contains(Surface.client))
          commandRow(command, includeArgs: true),
    ],
  };

  JsonMap message(MethodCall call) =>
      _history.message(call.params, chatOf(_hub, call.params));

  Future<JsonMap> send(MethodCall call) async {
    final params = call.params;
    if (!params.has('sessionKey')) {
      throw const OpenClawError.invalid(
        'session mutation target is unavailable',
        details: {
          'code': 'SESSION_MUTATION_TARGET_REQUIRED',
          'method': 'chat.send',
        },
      );
    }
    params.require(const ['message', 'idempotencyKey']);
    final target = chatOf(_hub, params);
    final runId = params.requireStr('idempotencyKey');
    // A message that was taken already is not measured by what came after it.
    if (_hub.relay.runs.find(runId) == null) _expectations(params, target);
    final queueMode = params.str('queueMode');
    final receipt = await _sender.send(
      call,
      target,
      text: params.str('message')!,
      runId: runId,
      files: readAttachments(params),
      options: SendOptions(
        // A level this phone does not have must not keep the message back.
        effort: ThinkingLevels.tryParse(params.str('thinking') ?? ''),
        context: _appContext(params),
        runsCommands: !params.flag('suppressCommandInterpretation'),
        steers: queueMode == 'steer',
        interrupts: queueMode == 'interrupt',
        delivers: params.flag('deliver'),
      ),
    );
    return receipt.answer;
  }

  /// Conditions under which the client wants the message to be sent at all.
  void _expectations(Params params, SessionTarget target) {
    final contract = params.str('expectedSessionRoutingContract')?.trim();
    if (contract != null &&
        contract.isNotEmpty &&
        contract.toLowerCase() != routingContract(_runtime)) {
      throw const OpenClawError.invalid(
        'session routing changed; review and retry',
        details: {'reason': 'session-routing-changed'},
      );
    }
    final session = target.record;
    for (final field in const ['expectedSessionId', 'sessionId']) {
      final wanted = params.str(field, min: 1);
      if (wanted != null && session != null && wanted != session.id) {
        throw const OpenClawError.invalid(
          'The destination session changed. Resolve it again before sending.',
          details: {'reason': 'session-incarnation-changed'},
        );
      }
    }
    if (session == null) return;
    if (params.flag('requireIdle') && _isBusy(session)) {
      throw const OpenClawError.unavailable(
        'Session is busy; retry when idle.',
        details: {'reason': 'chat-session-busy'},
        retryable: true,
      );
    }
    if (params.isNull('expectedLeafEntryId')) return;
    final leaf = params.str('expectedLeafEntryId', min: 1);
    if (leaf == null) return;
    final id = int.tryParse(leaf);
    final message = id == null
        ? null
        : _runtime.sessions.message(session.id, id);
    if (message == null || !message.isActive) {
      throw const OpenClawError.invalid(
        'active branch changed; review and retry',
        details: {'reason': 'active-leaf-changed'},
      );
    }
  }

  bool _isBusy(SessionRecord session) =>
      session.isRunning ||
      _runtime.sessions
          .snapshot(session.id, messageLimit: 0)
          .pending
          .isNotEmpty;

  /// What the user has on the screen of the client, for the model only. A page
  /// or a mail that is open there was written by somebody else.
  static String? _appContext(Params params) {
    final items = params.objects('appContext', max: 20);
    if (items == null || items.isEmpty) return null;
    final lines = [
      for (final item in items)
        [
          item.requireStr('title', max: 1000),
          ?item.str('uri', max: 4000),
          ?item.str('description', max: 10000),
        ].join('\n'),
    ];
    return 'The user has this open:\n'
        '${wrapUntrusted(lines.join('\n\n'), source: 'app_context')}';
  }

  Future<JsonMap> abort(MethodCall call) async {
    final params = call.params;
    final session = chatOf(_hub, params).record;
    final stopped = session == null
        ? const <String>[]
        : await stopRuns(_hub, session, runId: params.str('runId', min: 1));
    return {'ok': true, 'aborted': stopped.isNotEmpty, 'runIds': stopped};
  }

  /// Puts a text into the chat as if the agent had said it.
  Future<JsonMap> inject(MethodCall call) async {
    final params = call.params;
    params.require(const ['message']);
    final target = chatOf(_hub, params);
    final label = params.str('label', max: 100)?.trim() ?? '';
    final message = params.requireStr('message');
    final session = target.record;
    if (session == null) {
      throw const OpenClawError.invalid('session not found');
    }
    final text = label.isEmpty ? message : '[$label]\n\n$message';
    final now = _hub.context.clock.now();
    final ids = await _runtime.sessions.append(session.id, [
      MessageRecord(
        id: 0,
        sessionId: session.id,
        role: 'assistant',
        at: now,
        text: text,
      ),
    ]);
    final id = '${ids.single}';
    call.afterwards(
      () => _hub.broadcast('chat', {
        'runId': 'inject-$id',
        'sessionKey': target.key,
        'agentId': target.agentId,
        'seq': 0,
        'state': 'final',
        'message': assistantMessage(_hub.relay.scrub(text), at: now),
      }),
    );
    return {'ok': true, 'messageId': id};
  }
}
