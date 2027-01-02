import 'dart:async';

import '../api/live.dart';
import '../api/routines.dart';
import '../api/trouble.dart';

/// The routines of a machine, which can also be slow or fail.
final class FakeRoutineBook implements RoutineBook {
  FakeRoutineBook(
    this.machineId,
    List<Routine> routines, {
    this.canStop = true,
    this.canLimitRuns = true,
  }) : all = LiveValue(routines);

  final String machineId;

  /// By the id of the routine, newest first.
  final Map<String, List<RoutineRun>> history = {};

  /// Ids of routines that were run by hand.
  final List<String> started = [];

  /// What was asked, such as `delete routine-1`.
  final List<String> calls = [];

  /// What goes wrong the next time the machine is asked.
  Trouble? nextTrouble;

  /// What goes wrong every time, while it is there.
  Trouble? trouble;

  /// While it is there, the machine does not answer before it is completed.
  Completer<void>? gate;

  @override
  bool canStop;
  @override
  bool canLimitRuns;

  int _count = 0;

  @override
  final LiveValue<List<Routine>> all;

  Future<void> _ask(String call) async {
    calls.add(call);
    await gate?.future;
    final trouble = nextTrouble ?? this.trouble;
    nextTrouble = null;
    if (trouble != null) throw trouble;
  }

  /// Shows [routine] instead of the one with the same id, as if the machine had
  /// changed it.
  void put(Routine routine) {
    final rows = all.value;
    all.value = [
      for (final other in rows) other.id == routine.id ? routine : other,
      if (rows.every((other) => other.id != routine.id)) routine,
    ];
  }

  void _drop(Routine routine) => all.value = [
    for (final other in all.value)
      if (other.id != routine.id) other,
  ];

  @override
  Future<void> refresh() => _ask('refresh');

  Routine _build(String id, RoutineDraft draft, {Routine? from}) => Routine(
    machineId: machineId,
    agentId: draft.agentId,
    id: id,
    name: draft.name,
    timing: draft.timing,
    prompt: draft.prompt,
    model: draft.model,
    deliverTo: draft.deliverTo,
    isEnabled: draft.isEnabled || draft.timing is RunByHand,
    countsFrom: from?.countsFrom,
    nextRunAt: draft.timing is RunByHand ? null : from?.nextRunAt,
    lastRunAt: from?.lastRunAt,
    lastResult: from?.lastResult,
    lastError: from?.lastError,
    waitingFor: from?.waitingFor,
    repeatLimit: draft.repeatLimit,
    runCount: from?.runCount ?? 0,
    unreadCount: from?.unreadCount ?? 0,
    lastChange: from?.lastChange,
    triggerNews: from?.triggerNews,
  );

  Routine _seen(Routine routine, {RoutineResult? result, int? unread}) =>
      Routine(
        machineId: machineId,
        agentId: routine.agentId,
        id: routine.id,
        name: routine.name,
        timing: routine.timing,
        prompt: routine.prompt,
        model: routine.model,
        deliverTo: routine.deliverTo,
        isEnabled: routine.isEnabled,
        isDone: routine.isDone,
        countsFrom: routine.countsFrom,
        nextRunAt: routine.nextRunAt,
        lastRunAt: routine.lastRunAt,
        lastResult: result ?? routine.lastResult,
        lastError: routine.lastError,
        isResultWaiting: routine.isResultWaiting,
        waitingFor: routine.waitingFor,
        canEdit: routine.canEdit,
        revision: routine.revision,
        repeatLimit: routine.repeatLimit,
        runCount: routine.runCount,
        unreadCount: unread ?? routine.unreadCount,
        lastChange: routine.lastChange,
        triggerNews: routine.triggerNews,
      );

  @override
  Future<Routine> create(RoutineDraft draft) async {
    await _ask('create ${draft.name}');
    final routine = _build('routine-${++_count}', draft);
    put(routine);
    return routine;
  }

  @override
  Future<Routine> save(Routine routine, RoutineDraft draft) async {
    await _ask('save ${routine.id}');
    final saved = _build(routine.id, draft, from: routine);
    put(saved);
    return saved;
  }

  @override
  Future<void> setEnabled(Routine routine, {required bool enabled}) async {
    await _ask('setEnabled ${routine.id} $enabled');
    put(
      _build(
        routine.id,
        RoutineDraft(
          agentId: routine.agentId,
          name: routine.name,
          prompt: routine.prompt,
          timing: routine.timing,
          model: routine.model,
          deliverTo: routine.deliverTo,
          isEnabled: enabled,
          repeatLimit: routine.repeatLimit,
        ),
        from: routine,
      ),
    );
  }

  @override
  Future<void> delete(Routine routine) async {
    await _ask('delete ${routine.id}');
    _drop(routine);
  }

  @override
  RoutineRemoval remove(Routine routine) {
    final place = all.value.indexWhere((other) => other.id == routine.id);
    _drop(routine);
    return _FakeRemoval(
      delete: () => delete(routine),
      restore: () =>
          all.value = [...all.value]
            ..insert(place.clamp(0, all.value.length), routine),
    );
  }

  @override
  Future<void> run(Routine routine) async {
    await _ask('run ${routine.id}');
    started.add(routine.id);
  }

  @override
  Future<bool> stop(Routine routine) async {
    await _ask('stop ${routine.id}');
    if (routine.lastResult != RoutineResult.running) return false;
    put(_seen(routine, result: RoutineResult.stopped));
    return true;
  }

  @override
  Future<void> markRead(Routine routine) async {
    await _ask('markRead ${routine.id}');
    put(_seen(routine, unread: 0));
  }

  @override
  Future<List<RoutineRun>> runs(Routine routine, {int limit = 20}) async {
    await _ask('runs ${routine.id}');
    return [...?history[routine.id]?.take(limit)];
  }
}

final class _FakeRemoval implements RoutineRemoval {
  _FakeRemoval({required this._delete, required this._restore});

  final Future<void> Function() _delete;
  final void Function() _restore;
  bool _isOver = false;

  @override
  void undo() {
    if (_isOver) return;
    _isOver = true;
    _restore();
  }

  @override
  Future<void> finish() async {
    if (_isOver) return;
    _isOver = true;
    try {
      await _delete();
    } on Object {
      _restore();
      rethrow;
    }
  }
}
