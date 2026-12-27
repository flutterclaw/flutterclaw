import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'api_error.dart';
import 'api_turn.dart';
import 'run_log.dart';

/// One turn under the id a client controls it with.
final class Run {
  Run({
    required this.runId,
    required this.admissionId,
    required this.principalId,
    required this.createdAt,
    this.turn,
    this.log,
  }) : updatedAt = createdAt;

  final String runId;
  final String admissionId;
  final String principalId;
  final DateTime createdAt;
  DateTime updatedAt;

  /// The watch over the turn, while this process has one.
  ApiTurn? turn;

  /// The events of the turn, for runs that have an event stream.
  RunLog? log;

  /// A client asked for it to stop.
  bool isStopRequested = false;

  /// The approvals and questions of this run, by id.
  final Set<String> promptIds = {};

  String lastEvent = 'run.queued';

  bool get isOver => turn?.isOver ?? true;

  /// The generation of the turn, once it started.
  int? get generation => turn?.generation;
}

/// The runs the API knows by id.
///
/// The id of a run made by `/v1/runs` holds the id of its admission, so it is
/// still understood after a restart. The ids of the chat endpoints are only
/// known while this process lives.
final class RunBook {
  RunBook(
    this._runtime,
    this._clock, {
    this.retention = const Duration(hours: 1),
    this.maxKept = 100,
  });

  static const String prefix = 'run_';

  final ClawRuntime _runtime;
  final Clock _clock;
  final Duration retention;
  final int maxKept;
  final Map<String, Run> _runs = {};

  static String idOf(Admission admission) => '$prefix${admission.id}';

  void add(Run run) {
    _prune();
    _runs[run.runId] = run;
  }

  /// The run a client of [by] calls [runId]. Only the one who started a run
  /// may see it.
  Run require(String runId, Principal by) {
    var run = _runs[runId];
    if (run == null && runId.startsWith(prefix)) {
      final admission = _runtime.prompts.find(runId.substring(prefix.length));
      if (admission != null) {
        run = Run(
          runId: runId,
          admissionId: admission.id,
          principalId: admission.principalId,
          createdAt: admission.startedAt ?? _clock.now(),
        );
      }
    }
    if (run == null || run.principalId != by.id) {
      throw ApiError(404, 'Run not found: $runId', code: 'run_not_found');
    }
    return run;
  }

  /// Finished runs are forgotten after a while, the oldest first.
  void _prune() {
    final now = _clock.now();
    _runs.removeWhere(
      (_, run) => run.isOver && now.difference(run.updatedAt) >= retention,
    );
    if (_runs.length < maxKept) return;
    final over = _runs.values.where((run) => run.isOver).toList()
      ..sort((a, b) => a.updatedAt.compareTo(b.updatedAt));
    for (final run in over.take(_runs.length - maxKept + 1)) {
      _runs.remove(run.runId);
    }
  }
}
