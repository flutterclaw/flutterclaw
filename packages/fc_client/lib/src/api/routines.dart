import 'package:meta/meta.dart';

import 'chat.dart';
import 'live.dart';
import 'routine_triggers.dart';
import 'trouble.dart';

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

/// Never by itself, only when somebody starts it.
final class RunByHand extends RoutineTiming {
  const RunByHand();
}

/// Whenever something happens. Only phones with this app know such routines.
final class RunOnEvent extends RoutineTiming {
  const RunOnEvent(this.trigger);

  final RoutineTrigger trigger;
}

/// Something this app does not know how to edit. [text] is what the machine
/// says about it.
final class RunOtherwise extends RoutineTiming {
  const RunOtherwise(this.text);

  final String text;
}

enum RoutineResult {
  ok,
  failed,

  /// It worked, but its result did not reach the chat it was for. To run it
  /// again would do the work twice.
  notSent,

  /// It was due and did not start.
  skipped,

  /// It began and did not come to its end, because somebody stopped it or the
  /// machine went away.
  stopped,
  running,
}

/// The last change of a routine.
@immutable
final class RoutineChange {
  const RoutineChange({required this.by, this.at});

  /// Who made it, in the words of the machine: a device, a person or an agent.
  final String by;
  final DateTime? at;

  @override
  bool operator ==(Object other) =>
      other is RoutineChange && other.by == by && other.at == at;

  @override
  int get hashCode => Object.hash(by, at);
}

enum RoutineWaitKind {
  emptyBattery,

  /// The phone is too hot.
  overheated,

  /// The phone has no network.
  offline,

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
    this.countsFrom,
    this.nextRunAt,
    this.lastRunAt,
    this.lastResult,
    this.lastError,
    this.isResultWaiting = false,
    this.waitingFor,
    this.canEdit = true,
    this.revision,
    this.repeatLimit,
    this.runCount = 0,
    this.unreadCount = 0,
    this.lastChange,
    this.triggerNews,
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

  /// Whether it runs by itself at its time. Always true for [RunByHand].
  final bool isEnabled;

  /// It ran for the last time.
  final bool isDone;

  /// The time from which a changed interval counts, on machines that keep the
  /// beat of a routine. Null where it counts from the change.
  final DateTime? countsFrom;
  final DateTime? nextRunAt;
  final DateTime? lastRunAt;
  final RoutineResult? lastResult;

  /// Why the last run failed, or why its result was not sent. A sentence for
  /// people from this phone, and what the program said from others: lists show
  /// the `readableError` of it.
  final String? lastError;

  /// The last result is on its way to its chat, which is not connected, or has
  /// not taken it at the first try.
  final bool isResultWaiting;

  /// What holds it back although it is due. Null when nothing does, or when the
  /// machine does not say.
  final RoutineWait? waitingFor;

  /// False for routines that do more than this app can show.
  final bool canEdit;

  /// Null when the machine does not count.
  final int? revision;

  /// After how many runs it is over. Null when it goes on, when it runs once
  /// anyway, and when the machine knows no such limit.
  final int? repeatLimit;

  /// How many of these runs are over.
  final int runCount;

  /// Results nobody has read. 0 also when the machine does not say.
  final int unreadCount;

  /// Null when the machine does not say.
  final RoutineChange? lastChange;

  /// Of a routine that waits for something.
  final TriggerNews? triggerNews;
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
    this.isUnread = false,
  });

  final String id;
  final RoutineResult result;
  final DateTime? startedAt;
  final Duration? duration;

  /// The result, or its beginning, in the words of the agent.
  final String? summary;

  /// Why it failed or did not run, in the words of [Routine.lastError].
  final String? error;

  /// Where the whole run can be read.
  final ChatRef? chat;

  /// Nobody has seen it, as far as the machine says.
  final bool isUnread;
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
    this.repeatLimit,
  });

  final String agentId;
  final String name;
  final String prompt;
  final RoutineTiming timing;
  final String? model;
  final String? deliverTo;
  final bool isEnabled;

  /// After how many runs it is over; null when it goes on. Ignored where
  /// [RoutineBook.canLimitRuns] is false.
  final int? repeatLimit;
}

/// A routine that is no longer shown but still exists, so that the user can have
/// it back. No protocol can restore a deleted one with all it has.
abstract interface class RoutineRemoval {
  /// Shows it again. Does nothing after [finish].
  void undo();

  /// Deletes it. When that fails it is shown again and a [Trouble] is thrown.
  /// Does nothing after [undo] and the second time.
  Future<void> finish();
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

  /// Deletes it at once, with its results.
  Future<void> delete(Routine routine);

  /// Hides it at once and deletes it with [RoutineRemoval.finish]. Should the app
  /// end before that, the routine is still there.
  RoutineRemoval remove(Routine routine);

  /// Runs it now, besides its schedule.
  Future<void> run(Routine routine);

  /// Whether [stop] works on this machine.
  bool get canStop;

  /// Ends the run in progress. False when it was over already.
  Future<bool> stop(Routine routine);

  /// Whether the machine knows [Routine.repeatLimit].
  bool get canLimitRuns;

  /// Says that the user has seen all results of [routine].
  Future<void> markRead(Routine routine);

  /// Newest first.
  Future<List<RoutineRun>> runs(Routine routine, {int limit = 20});
}
