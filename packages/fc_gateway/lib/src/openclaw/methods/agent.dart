import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../auth/scopes.dart';
import '../encode/sessions.dart';
import '../wire/errors.dart';
import '../wire/hub.dart';
import '../wire/params.dart';
import '../wire/session_book.dart';
import '../wire/session_keys.dart';
import 'attachments_input.dart';
import 'chat_send.dart';
import 'method_table.dart';
import 'model_input.dart';

/// Adds `agent` and `agent.wait`, with which programs run the agent.
void registerAgentRuns(MethodTable table, OpenClawHub hub, ChatSender sender) {
  final runs = _AgentRuns(hub, sender);
  table
    ..add('agent', runs.run, scope: Scope.write)
    ..add('agent.wait', runs.wait, scope: Scope.write)
    // `openclaw agent --session-id` refuses to run without it.
    ..announceCapabilities(const ['agent-session-id-create-v1']);
}

final class _AgentRuns {
  const _AgentRuns(this._hub, this._sender);

  final OpenClawHub _hub;
  final ChatSender _sender;

  /// Fields that change what the run may do or where. Ignoring one would do
  /// something else than the program asked for.
  static const List<String> _unsupported = [
    'cwd',
    'swarmCollector',
    'swarmOutputSchema',
    'internalRuntimeHandoffId',
    'suppressPromptPersistence',
  ];

  Future<JsonMap> run(MethodCall call) async {
    final params = call.params..require(const ['message', 'idempotencyKey']);
    refuseFields(params, _unsupported);
    final runId = params.requireStr('idempotencyKey');
    final message = params.requireStr('message');
    if (_reset.hasMatch(message.trim())) call.needs(Scope.admin);
    final target = _target(params);
    final receipt = await _sender.send(
      call,
      target,
      text: message,
      runId: runId,
      files: readAttachments(params),
      options: SendOptions(
        model: readModel(
          call.runtime,
          params.str('model'),
          provider: _filled(params, 'provider'),
        ),
        effort: ThinkingLevels.tryParse(params.str('thinking') ?? ''),
        context: _filled(params, 'extraSystemPrompt'),
        delivers: params.flag('deliver'),
      ),
    );
    final admission = receipt.admission;
    // A command is answered at once.
    if (admission == null) return receipt.answer;
    call.accept({
      'runId': runId,
      'sessionKey': target.key,
      'agentId': target.agentId,
      'status': 'accepted',
      'acceptedAt': _hub.nowMs,
    });
    final end = await _hub.relay.runs.ended(admission.id);
    if (end == null || end.status == TurnStatus.interrupted) {
      return {
        'runId': runId,
        'status': 'timeout',
        'summary': 'aborted',
        'stopReason': 'rpc',
        'endedAt': (end?.at ?? _hub.context.clock.now()).millisecondsSinceEpoch,
      };
    }
    if (end.status == TurnStatus.error) {
      throw OpenClawError.unavailable(_errorOf(end));
    }
    return _result(end);
  }

  JsonMap _result(TurnCompleted end) {
    final session = _hub.context.runtime.sessions.find(end.sessionId);
    final info = session == null ? null : _hub.relay.rows.modelOf(session);
    return {
      'runId': end.submissionId,
      'status': 'ok',
      'summary': 'completed',
      'result': {
        'payloads': [
          if (!end.isSilent && end.text.isNotEmpty)
            {'text': _hub.relay.scrub(end.text), 'mediaUrl': null},
        ],
        'meta': {
          'durationMs': end.duration.inMilliseconds,
          'agentMeta': {
            'sessionId': end.sessionId,
            'provider': ?(end.model ?? info?.ref)?.provider,
            'model': ?(end.model ?? info?.ref)?.model,
            'contextTokens': ?info?.contextWindow,
            'usage': {
              'input': end.usage.contextTokens,
              'output': end.usage.output,
            },
          },
        },
      },
    };
  }

  String _errorOf(TurnCompleted end) => _hub.relay.scrub(switch (end.failure) {
    final failure? => modelTrouble(
      failure,
      _hub.context.runtime.say,
      time: (now: end.at, zone: _hub.context.runtime.host.status.timeZone),
    ),
    null => _hub.context.runtime.say('The run failed.'),
  });

  SessionTarget _target(Params params) {
    final book = _hub.relay.book;
    final agentId = _filled(params, 'agentId');
    final key = _filled(params, 'sessionKey');
    if (key != null) return book.target(key, agentId: agentId);
    final sessionId = _filled(params, 'sessionId');
    if (sessionId == null) {
      return book.target(SessionKeys.mainKey, agentId: agentId);
    }
    if (book.targetOfId(sessionId) case final known?) return known;
    if (!params.flag('createSessionIfMissing')) {
      throw OpenClawError.invalid('No session found: $sessionId');
    }
    // The id a program made up is the name of the chat from now on.
    return book.target('explicit:$sessionId', agentId: agentId);
  }

  Future<JsonMap> wait(MethodCall call) async {
    final runId = call.params.requireStr('runId').trim();
    final timeout = Duration(
      milliseconds:
          call.params.integer('timeoutMs', min: 0) ??
          const Duration(seconds: 30).inMilliseconds,
    );
    final runs = _hub.relay.runs;
    final deadline = Completer<TurnCompleted?>();
    final timer = Timer(timeout, () => deadline.complete(null));
    final TurnCompleted? end;
    try {
      final id = runs.find(runId)?.id ?? _liveId(runId);
      end = await Future.any([
        // Nobody knows the run yet, but it may still be on its way.
        if (id != null) runs.ended(id),
        deadline.future,
      ]);
    } finally {
      timer.cancel();
    }
    if (end == null) return _withoutEnd(runId);
    return {
      'runId': runId,
      'status': switch (end.status) {
        TurnStatus.error => 'error',
        TurnStatus.interrupted => 'timeout',
        _ => 'ok',
      },
      'startedAt': end.at.subtract(end.duration).millisecondsSinceEpoch,
      'endedAt': end.at.millisecondsSinceEpoch,
      if (end.status == TurnStatus.error) 'error': _errorOf(end),
      if (end.status == TurnStatus.interrupted) 'stopReason': 'rpc',
    };
  }

  /// The run is not over, or it ended while nobody listened. Then only the
  /// outcome is known.
  JsonMap _withoutEnd(String runId) => {
    'runId': runId,
    'status': switch (_hub.relay.runs.find(runId)?.outcome) {
      AdmissionOutcome.completed => 'ok',
      AdmissionOutcome.failed => 'error',
      _ => 'timeout',
    },
  };

  /// A run that began in the app or in another client.
  String? _liveId(String runId) => _hub.relay.liveRun(runId)?.admissionId;

  static String? _filled(Params params, String field) {
    final text = params.str(field)?.trim() ?? '';
    return text.isEmpty ? null : text;
  }

  static final RegExp _reset = RegExp(r'^/(?:new|reset)\b');
}
