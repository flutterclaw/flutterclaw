import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../../api/cron.dart';
import '../../api/principal.dart';
import '../../api/tool.dart';
import '../../kernel/kernel.dart';
import 'named_tools.dart';
import 'session_state.dart' show hasReadStrangers;
import 'surface_resolver.dart';

/// The tools that runs of a routine wanted to use and that the user has not
/// allowed it, until the user has heard of them.
///
/// Nobody is there to ask while it runs, and the answer of the agent, "I could
/// not look at your calendar", does not say what there is to do about it.
final class MissingPermissions {
  const MissingPermissions(this._kernel);

  final Kernel _kernel;

  static String keyOf(String jobId) => 'cron.missing.$jobId';

  ({Set<String> wanted, Set<String> told}) _noteOf(String jobId) {
    final note = tryDecodeJsonObject(_kernel.store.meta.read(keyOf(jobId)));
    return (
      wanted: {...?note?.strings('wanted')},
      told: {...?note?.strings('told')},
    );
  }

  void _note(String jobId, Set<String> wanted, Set<String> told) =>
      _kernel.store.meta.write(
        keyOf(jobId),
        jsonEncode({
          'wanted': [...wanted],
          'told': [...told],
        }),
      );

  /// A run was refused [tool]. Not noted after text of others: that may be what
  /// wants to have it. The page of the routine shows it all the same.
  void refused(ToolContext context, String tool) {
    final origin = originOf(_kernel, context.principal, context.sessionId);
    final sessionId = origin.sessionId;
    if (origin.surface != Surface.scheduled || sessionId == null) return;
    final jobId = _kernel.store.cron.jobOf(sessionId);
    if (jobId == null ||
        NamedTools(_kernel).isTakenAway(jobId, tool) ||
        {
          sessionId,
          ?context.sessionId,
        }.any((id) => hasReadStrangers(_kernel, id))) {
      return;
    }
    final (:wanted, :told) = _noteOf(jobId);
    if (told.contains(tool) || !wanted.add(tool)) return;
    _note(jobId, wanted, told);
  }

  /// What the user has to hear of now. It counts as told from then on.
  List<String> takeNew(CronJob job) {
    final (:wanted, :told) = _noteOf(job.id);
    if (wanted.isEmpty) return const [];
    _note(job.id, const {}, {...told, ...wanted});
    return wanted.toList()..sort();
  }

  /// The user has decided about what [jobId] may use. What is refused after that
  /// is news again.
  void decided(String jobId) => _kernel.store.meta.write(keyOf(jobId), null);
}
