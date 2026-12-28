import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../encode/message_rows.dart';
import '../wire/method_table.dart';
import '../wire/params.dart';
import '../wire/path_veil.dart';
import '../wire/refusals.dart';

/// The helpers an agent started, and the programs it left running.
///
/// A helper works in a session of its own, whose id is also the id of the
/// helper here.
void addSubagentMethods(MethodTable table) {
  const session = {'session_id': Param.text};
  const helper = {'session_id': Param.text, 'subagent_id': Param.text};
  table
    ..add(
      'subagent.list',
      family: MethodFamily.shared,
      required: session,
      handler: (call) => {
        'subagents': [
          for (final child in _working(call.runtime, call.session().id))
            _row(child),
        ],
        'delegations': const <Object?>[],
        'outcomes': const <Object?>[],
      },
    )
    ..add('subagent.roster', family: MethodFamily.shared, handler: _roster)
    ..add(
      'subagent.tail',
      family: MethodFamily.shared,
      required: helper,
      handler: _tail,
    )
    ..add(
      'subagent.interrupt',
      family: MethodFamily.shared,
      required: helper,
      isOrdered: false,
      handler: _interrupt,
    )
    ..add(
      'subagent.steer',
      family: MethodFamily.shared,
      required: {...helper, 'text': Param.text},
      isOrdered: false,
      handler: _steer,
    )
    // Programs the agent leaves running belong to its terminal, which the
    // runtime does not show. So there are none to list or to stop.
    ..add(
      'process.list',
      family: MethodFamily.shared,
      required: session,
      handler: (call) {
        call.session();
        return const {'processes': <Object?>[]};
      },
    )
    ..add(
      'process.kill',
      family: MethodFamily.shared,
      required: {...session, 'process_id': Param.text},
      handler: (call) {
        call.session();
        throw refusal('process_not_found');
      },
    )
    // What `/stop` of a client asks for after it stopped the answer.
    ..add(
      'process.stop',
      family: MethodFamily.shared,
      required: session,
      isOrdered: false,
      handler: (call) async {
        final helpers = _working(call.runtime, call.session().id);
        for (final helper in helpers) {
          await _stop(call.runtime, helper.id);
        }
        return {'killed': 0, 'delegations': helpers.length};
      },
    );
}

/// The helpers of a session that are not done, oldest first.
List<SessionRecord> _working(ClawRuntime runtime, String parentId) => [
  for (final session in runtime.sessions.active)
    if (session.source == SessionSource.subagent &&
        session.parentId == parentId)
      session,
]..sort((a, b) => a.startedAt.compareTo(b.startedAt));

JsonMap _row(SessionRecord child) => {
  'subagent_id': child.id,
  'parent_id': null,
  'depth': 1,
  'goal': child.title ?? '',
  'task_index': 0,
  'model': child.model?.model,
  'started_at': child.startedAt.epochSeconds,
  'status': child.isRunning ? 'running' : 'queued',
  'tool_count': child.toolCallCount,
  'accepting_steer': child.isRunning,
};

JsonMap _roster(HermesCall call) {
  final parents = <String>{
    for (final session in call.runtime.sessions.active)
      if (session.source == SessionSource.subagent &&
          session.agentId == call.agent.id)
        ?session.parentId,
  };
  return {
    'sessions': [
      for (final parent in parents)
        if (_working(call.runtime, parent) case final children)
          {
            'session_id': parent,
            'subagents': children.length,
            'background': 0,
            'tasks': [
              for (final child in children)
                {
                  'subagent_id': child.id,
                  'goal': child.title ?? '',
                  'status': child.isRunning ? 'running' : 'queued',
                  'started_at': child.startedAt.epochSeconds,
                },
            ],
          },
    ],
  };
}

/// Null when the session has no such helper.
SessionRecord? _child(HermesCall call) {
  final parent = call.session();
  final child = call.runtime.sessions.find(call.text('subagent_id'));
  return child != null &&
          child.source == SessionSource.subagent &&
          child.parentId == parent.id
      ? child
      : null;
}

/// How much of what a helper wrote is shown.
const int _maxTail = 16384;

JsonMap _tail(HermesCall call) {
  final child = _child(call);
  if (child == null) {
    return {'subagent_id': call.text('subagent_id'), 'available': false};
  }
  final snapshot = call.runtime.sessions.snapshot(child.id, messageLimit: 20);
  // The answer is veiled as a whole. Of a text still being written, what
  // could be the beginning of a path is left for the next look.
  final live = snapshot.live?.text;
  final text = [
    for (final message in snapshot.messages ?? const <MessageRecord>[])
      if (message.role != 'user') messageText(message),
    if (live != null) PathVeil(call.runtime).stream().add(live),
  ].where((part) => part.trim().isNotEmpty).join('\n\n');
  final isCut = text.length > _maxTail;
  return {
    'subagent_id': child.id,
    'available': true,
    'text': isCut ? text.substring(text.length - _maxTail) : text,
    'truncated': isCut,
  };
}

Future<JsonMap> _interrupt(HermesCall call) async {
  final child = _child(call);
  final runtime = call.runtime;
  final isWorking =
      child != null && runtime.sessions.active.any((s) => s.id == child.id);
  if (isWorking) await _stop(runtime, child.id);
  return {'found': isWorking, 'subagent_id': call.text('subagent_id')};
}

/// Stops a helper, and what waits in its chat.
Future<void> _stop(ClawRuntime runtime, String id) async {
  final waiting = runtime.sessions.snapshot(id, messageLimit: 0);
  for (final admission in waiting.pending) {
    if (admission.status == AdmissionStatus.queued) {
      await _cancel(runtime, admission.id);
    }
  }
  await runtime.prompts.interrupt(id, holdQueue: false);
}

Future<void> _cancel(ClawRuntime runtime, String admissionId) async {
  try {
    await runtime.prompts.cancel(admissionId);
  } on RuntimeRefusal catch (refused) {
    // It started just now; the interrupt that follows stops it.
    if (refused.reason != RefusalReason.admissionStarted) rethrow;
  }
}

Future<JsonMap> _steer(HermesCall call) async {
  final child = _child(call);
  final text = call.text('text');
  final receipt = child == null || !child.isRunning
      ? null
      : await call.runtime.prompts.steer(child.id, text, by: call.principal);
  return {
    'status': receipt?.accepted ?? false ? 'queued' : 'rejected',
    'subagent_id': call.text('subagent_id'),
    'text': text,
  };
}
