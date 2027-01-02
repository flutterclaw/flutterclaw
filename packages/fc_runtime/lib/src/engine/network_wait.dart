import 'dart:async';

import '../api/event.dart';
import '../api/principal.dart';
import 'lease_keeper.dart';
import 'parts.dart';
import 'stand_in.dart';
import 'turn.dart';

/// Keeps a turn whose model is out of reach because the phone is offline, and
/// returns whether it is worth asking again. Until then the turn has no lease
/// and no place among the sessions, so waiting costs nothing and holds up
/// nobody.
///
/// [wasOnline] is how it was when the model was asked.
Future<bool> waitForNetwork(Turn turn, {required bool wasOnline}) async {
  final kernel = turn.kernel;
  if (!_mayWait(turn)) return false;
  // It came back while the last model was asked.
  if (kernel.host.status.isOnline) return !wasOnline;
  if (await _hasOtherModel(turn)) return true;
  // First the mark: without a lease the process can end at any moment.
  markSuspended(kernel, turn.admissionId, isSuspended: true);
  kernel.subagents.holdTime(turn.sessionId, isHeld: true);
  turn.feed.status('waiting_network', kernel.say('Waiting for the network'));
  turn.lease.release();
  kernel.turns.leavePlace(turn.sessionId);
  if (!await _comesBack(turn)) return false;
  await kernel.turns.takePlace(turn.sessionId);
  await turn.lease.take(turn.cancel);
  kernel.subagents.holdTime(turn.sessionId, isHeld: false);
  markSuspended(kernel, turn.admissionId, isSuspended: false);
  turn.feed.clearWaiting();
  return true;
}

/// A call is over long before, a routine has its own rule for a phone without a
/// network, and a server at home is not reached through the internet.
bool _mayWait(Turn turn) {
  if (turn.exchange != null || turn.isOutOfTime) return false;
  final kernel = turn.kernel;
  final origin =
      kernel.store.subagents
          .chainOf(turn.sessionId)
          .lastOrNull
          ?.parentPrincipal ??
      turn.by;
  if (origin.surface == Surface.scheduled) return false;
  final atHome = {
    for (final view in kernel.models.providers)
      if (view.isLocal) view.id,
  };
  return turn.models.any((ref) => !atHome.contains(ref.provider));
}

/// The network was there when the turn began, so nobody has looked for a model
/// at home. One that was found and failed is not asked again and again.
Future<bool> _hasOtherModel(Turn turn) async {
  if (turn.standIn?.reason == StandInReason.offline) return false;
  await chooseStandIn(turn);
  return turn.standIn?.reason == StandInReason.offline;
}

Future<bool> _comesBack(Turn turn) async {
  final host = turn.kernel.host;
  final timings = turn.kernel.turns.timings;
  final online = Completer<bool>();
  final changes = host.statusChanges.listen((status) {
    if (status.isOnline && !online.isCompleted) online.complete(true);
  });
  final waiting = turn.cancel.child();
  try {
    if (host.status.isOnline) return true;
    final patience = turn.by.surface == Surface.directMessage
        ? timings.networkPatienceInMessenger
        : timings.networkPatience;
    return await Future.any([
      online.future,
      waiting.delay(patience).then((_) => host.status.isOnline),
    ]);
  } finally {
    waiting
      ..cancel()
      ..dispose();
    unawaited(changes.cancel());
  }
}
