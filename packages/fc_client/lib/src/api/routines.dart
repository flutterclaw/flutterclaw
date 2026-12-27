import 'package:meta/meta.dart';

import 'chat.dart';
import 'live.dart';

/// When a routine runs.
@immutable
sealed class RoutineTiming {
  const RoutineTiming();
}

final class RunOnce extends RoutineTiming {
  const RunOnce(this.at);

  final DateTime at;
}

final class RunEvery extends RoutineTiming {
  const RunEvery(this.interval);

  final Duration interval;
}

/// Five fields of cron, in [timeZone] or in that of the machine.
final class RunByCron extends RoutineTiming {
  const RunByCron(this.expression, {this.timeZone});

  final String expression;
  final String? timeZone;
}

/// Something this app does not know how to edit. [text] is what the machine
/// says about it.
final class RunOtherwise extends RoutineTiming {
  const RunOtherwise(this.text);

  final String text;
}

enum RoutineResult { ok, failed, skipped, running }

enum RoutineWaitKind {
  emptyBattery,

  /// The phone is too hot.
  overheated,

  /// The agent works on something else.
  busy,

  /// The agent has hours in which it works, and this is not one of them.
  offHours,

  /// Something else, in the words of the machine.
  other,
}

/// Why a routine that is due has not started. It starts by itself when that is
/// over.
@immutable
final class RoutineWait {
  const RoutineWait(this.kind, {this.text = ''});

  final RoutineWaitKind kind;

  /// What the machine says, in English.
  final String text;

  @override
  bool operator ==(Object other) =>
      other is RoutineWait && other.kind == kind && other.text == text;

  @override
  int get hashCode => Object.hash(kind, text);
}

/// Something an agent does by itself. Hermes and OpenClaw call it a cron job.
@immutable
final class Routine {
  const Routine({
    required this.machineId,
    required this.agentId,
    required this.id,
    required this.name,
    required this.timing,
    this.prompt = '',
    this.model,
    this.deliverTo,
    this.isEnabled = true,
    this.isDone = false,
    this.nextRunAt,
    this.lastRunAt,
    this.lastResult,
    this.lastError,
    this.waitingFor,
    this.canEdit = true,
    this.revision,
  });

  final String machineId;
  final String agentId;
  final String id;
  final String name;
  final RoutineTiming timing;

  /// What the agent is told.
  final String prompt;
  final String? model;

  /// Where the result goes, as the machine names it. Null for a chat of its own.
  final String? deliverTo;
  final bool isEnabled;

  /// It ran for the last time.
  final bool isDone;
  final DateTime? nextRunAt;
  final DateTime? lastRunAt;
  final RoutineResult? lastResult;
  final String? lastError;

  /// What holds it back although it is due. Null when nothing does, or when the
  /// machine does not say.
  final RoutineWait? waitingFor;

  /// False for routines that do more than this app can show.
  final bool canEdit;

  /// Null when the machine does not count.
  final int? revision;
}

@immutable
final class RoutineRun {
  const RoutineRun({
    required this.id,
    required this.result,
    this.startedAt,
    this.duration,
    this.summary,
    this.error,
    this.chat,
  });

  final String id;
  final RoutineResult result;
  final DateTime? startedAt;
  final Duration? duration;
  final String? summary;
  final String? error;

  /// Where the whole run can be read.
  final ChatRef? chat;
}

/// What the user can say about a routine.
@immutable
final class RoutineDraft {
  const RoutineDraft({
    required this.agentId,
    required this.name,
    required this.prompt,
    required this.timing,
    this.model,
    this.deliverTo,
    this.isEnabled = true,
  });

  final String agentId;
  final String name;
  final String prompt;
  final RoutineTiming timing;
  final String? model;
  final String? deliverTo;
  final bool isEnabled;
}

/// The routines of one machine.
abstract interface class RoutineBook {
  /// Those of all agents. Followed until the last listener is gone.
  Live<List<Routine>> get all;

  Future<void> refresh();

  Future<Routine> create(RoutineDraft draft);

  /// Changes what [draft] says and keeps everything else of [routine], also
  /// what this app does not know.
  Future<Routine> save(Routine routine, RoutineDraft draft);

  Future<void> setEnabled(Routine routine, {required bool enabled});

  Future<void> delete(Routine routine);

  /// Runs it now, besides its schedule.
  Future<void> run(Routine routine);

  /// Newest first.
  Future<List<RoutineRun>> runs(Routine routine, {int limit = 20});
}
