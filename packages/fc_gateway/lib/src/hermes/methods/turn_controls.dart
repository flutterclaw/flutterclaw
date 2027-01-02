import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../encode/mutation_rows.dart';
import '../wire/method_table.dart';
import '../wire/params.dart';
import '../wire/refusals.dart';

final Logger _log = Logger('fc.hermes.controls');

/// Stopping and correcting the turn that runs. None of these wait for other
/// calls of the session, which may take as long as the turn.
void addTurnControlMethods(MethodTable table) {
  const turn = {'session_id': Param.text, 'execution_generation': Param.whole};
  const correction = {'voice_aside': Param.object, 'attachments': Param.list};
  table
    ..add(
      'session.interrupt',
      required: turn,
      optional: {'hold_queue': Param.flag},
      isOrdered: false,
      handler: _interrupt,
    )
    ..add(
      'session.steer',
      required: {...turn, 'text': Param.text},
      optional: correction,
      isOrdered: false,
      handler: (call) => _correct(call, isRedirect: false),
    )
    ..add(
      'session.redirect',
      required: {...turn, 'text': Param.text},
      optional: correction,
      isOrdered: false,
      handler: (call) => _correct(call, isRedirect: true),
    );
}

/// Asks the turn to stop and does not wait for it: a tool can take a moment,
/// and the events tell when it is over.
void stopTurn(
  ClawRuntime runtime,
  String sessionId, {
  required int generation,
  bool holdQueue = false,
}) => unawaited(
  runtime.prompts
      .interrupt(sessionId, generation: generation, holdQueue: holdQueue)
      .onError<RuntimeRefusal>(
        // The turn ended by itself in the meantime.
        (refused, _) => _log.fine('Not stopped: ${refused.reason.token}'),
      ),
);

/// A late tap names a turn that is over and must not stop the next one. The
/// last turn may be named again, which does nothing.
///
/// The answer goes first: clients mark a reply as interrupted only when they
/// hear that it was still running before they hear that it ended. An agent on a
/// computer takes a moment to stop. Ours ends at once, and what arrives in one
/// piece is one moment for a client, whatever its order.
JsonMap _interrupt(HermesCall call) {
  final session = call.session();
  final generation = call.whole('execution_generation');
  if (session.generation != generation) throw staleTurn(session);
  if (session.isRunning) {
    call.afterAnswer(() {
      call.client.letItRead();
      stopTurn(
        call.runtime,
        session.id,
        generation: generation,
        holdQueue: call.flag('hold_queue'),
      );
    });
  }
  return sessionHandle(call.runtime, session);
}

/// The turn changed while the call was on its way. When only the turn is over,
/// the number the client has is still the right one.
RpcError _overtaken(HermesCall call, int generation) {
  final session = call.session();
  return session.generation == generation
      ? refusal('stale_generation', field: 'execution_state')
      : staleTurn(session);
}

Future<JsonMap> _correct(HermesCall call, {required bool isRedirect}) async {
  final session = call.session();
  final generation = call.whole('execution_generation');
  final text = call.text('text');
  // Files go with a prompt. The tools of a running turn could not open them.
  if (call.has('attachments')) {
    if (isRedirect) throw invalidParams();
    throw refusal('unsupported_control', field: 'attachments');
  }
  if (text.trim().isEmpty) throw invalidParams();
  if (session.generation != generation) throw staleTurn(session);
  final prompts = call.runtime.prompts;
  final receipt = await (isRedirect ? prompts.redirect : prompts.steer)(
    session.id,
    text,
    by: call.principal,
    generation: generation,
  );
  if (!receipt.accepted) {
    if (receipt.detail == RefusalReason.staleGeneration.token) {
      throw _overtaken(call, generation);
    }
    if (receipt.detail == RefusalReason.permissionDenied.token) {
      throw permissionDenied();
    }
  }
  return {
    'status': !receipt.accepted
        ? 'rejected'
        : isRedirect
        ? 'redirected'
        : 'queued',
    'text': text,
    'execution_generation': generation,
    'authority_epoch': call.runtime.identity.authorityEpoch,
    'submission_id': ?receipt.submissionId,
    // The client may send the text as its next prompt instead.
    if (!receipt.accepted) 'delivered': false,
  };
}
