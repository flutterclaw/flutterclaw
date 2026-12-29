import '../api/principal.dart';
import '../api/prompt.dart';
import '../kernel/kernel.dart';

/// Whether nobody waits for the next prompt of a session: it belongs to a
/// routine that came due by itself, or to a subagent of one.
///
/// It depends on who asked, not on the session: people also write in the
/// conversation of a routine, and start one by hand.
bool isUnattended(Kernel kernel, String sessionId) {
  final store = kernel.store;
  final next = store.admissions
      .open(sessionId)
      .where((admission) => admission.status == AdmissionStatus.queued)
      .firstOrNull;
  if (next == null) return false;
  var by = store.admissions.principalOf(next.id);
  var origin = sessionId;
  if (by.surface == Surface.subagent) {
    final row = store.subagents.chainOf(sessionId).lastOrNull;
    if (row == null) return true;
    by = row.parentPrincipal;
    origin = row.parentSessionId;
  }
  return by.surface == Surface.scheduled && !store.cron.isStartedByHand(origin);
}
