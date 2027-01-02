import 'dart:convert';

import 'package:crypto/crypto.dart';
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
  if (change is ChangeModel) {
    if (_consentNeeded(call, session!, change) case final question?) {
      return question;
    }
  }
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

/// The question before a chat changes to a model that whoever picks it has to
/// agree to, or null. Nothing is written. The same change with this `confirm` is
/// the yes: it is good for this model in place of this one, until the chat goes
/// on.
JsonMap? _consentNeeded(
  HermesCall call,
  SessionRecord session,
  ChangeModel change,
) {
  final runtime = call.runtime;
  final agent = runtime.agents.find(session.agentId);
  final wanted = change.model;
  final current =
      session.model ?? (agent == null ? null : runtime.models.modelOf(agent));
  if (wanted == null || wanted == current) return null;
  final message = consentFor(runtime.models.info(wanted), runtime.say);
  if (message == null) return null;
  final token =
      '${sha256.convert(utf8.encode(jsonEncode([session.id, session.generation, '$current', '$wanted'])))}';
  if (call.object('payload')['confirm'] == token) return null;
  return {
    'session_id': session.id,
    'revision': session.revision,
    'execution_generation': session.generation,
    'operation': 'model',
    'status': 'confirmation_required',
    'confirm_required': true,
    'confirm': token,
    'target_model': wanted.model,
    'target_provider': wanted.provider,
    'confirm_message': message,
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
