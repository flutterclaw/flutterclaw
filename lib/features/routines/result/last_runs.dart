import 'package:fc_client/fc_client.dart';

import 'run_report.dart';

/// The last runs of one routine and what the latest of them brought, fetched
/// once for all parts of its page.
final class LastRuns {
  (String, DateTime?, RoutineResult?, int)? _about;
  int _revision = 0;
  Future<List<RoutineRun>>? _runs;
  Future<LatestRun?>? _latest;

  /// Fetch again at the next opportunity: the user asked for it.
  void forget() => _revision++;

  /// Another one whenever there may be something new about [routine].
  Object about(Routine routine) =>
      (routine.id, routine.lastRunAt, routine.lastResult, _revision);

  Future<List<RoutineRun>> of(Machine machine, Routine routine) {
    _renew(routine);
    return _runs ??= _kept(machine.routines!.runs(routine), () => _runs = null);
  }

  /// The latest run that is over, or null when there was none.
  Future<LatestRun?> latest(Machine machine, Routine routine) {
    _renew(routine);
    return _latest ??= _kept(_read(machine, routine), () => _latest = null);
  }

  Future<LatestRun?> _read(Machine machine, Routine routine) async {
    final run = (await of(
      machine,
      routine,
    )).where((run) => run.result != RoutineResult.running).firstOrNull;
    if (run == null) return null;
    final chat = run.chat;
    return LatestRun(
      run,
      chat == null
          ? const RunReport(isRead: false)
          : await readRun(machine, chat),
    );
  }

  void _renew(Routine routine) {
    final about = (
      routine.id,
      routine.lastRunAt,
      routine.lastResult,
      _revision,
    );
    if (about == _about) return;
    _about = about;
    _runs = _latest = null;
  }

  /// A failure is not kept, so that trying again asks again.
  static Future<T> _kept<T>(Future<T> found, void Function() onFailed) =>
      found.onError<Exception>((error, trace) {
        onFailed();
        Error.throwWithStackTrace(error, trace);
      });
}

final class LatestRun {
  const LatestRun(this.run, this.report);

  final RoutineRun run;
  final RunReport report;
}
