import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../encode/message_rows.dart';
import '../encode/mutation_rows.dart';
import '../wire/method_table.dart';
import '../wire/params.dart';
import '../wire/refusals.dart';
import 'session_changes.dart';
import 'session_open.dart';

/// `session.mutate`: every change of a session outside of a turn, each exactly
/// once for its `request_id`.
void addSessionMutateMethod(MethodTable table) => table.add(
  'session.mutate',
  required: {
    'session_id': Param.text,
    'request_id': Param.text,
    'expected_revision': Param.whole,
    'operation': Param.text,
    'payload': Param.object,
  },
  optional: {'expected_generation': Param.whole},
  handler: _mutate,
);

Future<JsonMap> _mutate(HermesCall call) async {
  final sessions = call.runtime.sessions;
  final id = call.text('session_id');
  // A repeated request must find its receipt even if the session is gone.
  final session = sessions.find(id);
  if (session == null && call.text('operation') != 'delete') throw notFound();
  if (session != null && call.namesAgent && session.agentId != call.agent.id) {
    throw notFound();
  }
  final change = session == null
      ? DeleteSession(keepPinned: call.object('payload').flag('keep_pinned'))
      : parseChange(
          call.runtime,
          session,
          call.text('operation'),
          call.object('payload'),
          hasGeneration: call.has('expected_generation'),
        );
  final target = change is RewindSession
      ? _rewound(call, id, change.messageId)
      : null;
  final receipt = await sessions.mutate(
    SessionMutation(
      sessionId: id,
      requestId: call.text('request_id'),
      change: change,
      expectedRevision: call.whole('expected_revision'),
      expectedGeneration: call.optWhole('expected_generation'),
    ),
    by: call.principal,
  );
  if (change is BranchSession) _openBranch(call, receipt.targetSessionId);
  return {
    ...mutationRow(
      receipt,
      call.runtime.say,
      session: sessions.find(id),
      agent: call.agent,
    ),
    if (target != null) ...{
      'target_message': messageRow(target, say: call.runtime.say),
      'new_head_id': _headOf(call.runtime, id),
      'replacement_message_id': null,
    },
  };
}

/// The user message a rewind goes back to, which clients put into the composer
/// again.
MessageRecord _rewound(HermesCall call, String sessionId, int messageId) {
  final message = call.runtime.sessions.message(sessionId, messageId);
  if (message == null || message.role != 'user') {
    throw invalidParams(
      field: 'target_message_id',
      detail: 'target user message is no longer in session history',
    );
  }
  return message;
}

int? _headOf(ClawRuntime runtime, String sessionId) => runtime.sessions
    .messages(sessionId, const MessageQuery(limit: 1))
    .messages
    .lastOrNull
    ?.id;

/// The client goes on in the branch at once, so it is opened for it.
void _openBranch(HermesCall call, String? branch) {
  if (branch == null || call.client.isAttached(branch)) return;
  openSession(call, branch, omitMessages: true);
}
