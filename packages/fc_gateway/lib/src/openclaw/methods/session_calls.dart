import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../wire/errors.dart';
import '../wire/hub.dart';
import '../wire/params.dart';
import '../wire/run_relay.dart';
import '../wire/session_book.dart';
import 'method_table.dart';

/// What the methods that start and change conversations have in common.
final class SessionCalls {
  const SessionCalls(this._hub);

  final OpenClawHub _hub;

  RunRelay get _relay => _hub.relay;

  ClawRuntime get _runtime => _hub.context.runtime;

  /// The conversation that [field] of a request names.
  SessionTarget targetOf(Params params, {String field = 'key'}) => _relay.book
      .target(params.requireStr(field), agentId: params.str('agentId', min: 1));

  Future<MutationReceipt> change(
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

  /// The answer about a conversation that was made or changed.
  JsonMap changed(SessionTarget target, SessionRecord session) => {
    'ok': true,
    'key': target.key,
    'entry': _relay.rows.entry(session, nowMs: _hub.nowMs),
    'resolved': _relay.rows.resolved(session),
  };

  /// The message of the user from which a request goes back or branches off.
  (SessionTarget, SessionRecord, MessageRecord) userMessage(Params params) {
    params.require(const ['sessionKey', 'entryId']);
    final target = targetOf(params, field: 'sessionKey');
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
