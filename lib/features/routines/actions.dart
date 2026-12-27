import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../words/words.dart';
import 'groups.dart';
import 'schedule/by_hand.dart';
import 'support.dart';

/// What can be done with a routine, the same in the list and on its page.
///
/// Every action says when it failed, and a second tap does nothing while the
/// first is at work.
mixin RoutineActing<W extends StatefulWidget> on State<W>, Acting<W> {
  bool isSwitching(RoutineEntry entry) => isBusy('switch ${entry.key}');
  bool isStarting(RoutineEntry entry) => isBusy('run ${entry.key}');
  bool isDeleting(RoutineEntry entry) => isBusy('delete ${entry.key}');

  /// Pauses or resumes. Either can be taken back from the notice.
  Future<void> setRoutineEnabled(
    RoutineEntry entry, {
    required bool enabled,
    bool undoable = true,
  }) async {
    final book = entry.machine.routines!;
    final routine = _latest(entry);
    final done = await act(
      () => book.setEnabled(routine, enabled: enabled),
      key: 'switch ${entry.key}',
    );
    if (!done || !mounted) return;
    FcHaptics.toggled();
    if (!undoable) return;
    final words = context.words;
    showFcNotice(
      context,
      enabled
          ? words.routinesResumedNotice(routine.name)
          : words.routinesPausedNotice(routine.name),
      action: words.appUndo,
      onAction: () =>
          setRoutineEnabled(entry, enabled: !enabled, undoable: false),
    );
  }

  Future<void> runRoutine(RoutineEntry entry) async {
    final routine = _latest(entry);
    await act(
      () => entry.machine.routines!.run(routine),
      key: 'run ${entry.key}',
      done: context.words.routinesStarted(routine.name),
    );
  }

  /// Asks first, because a machine cannot bring a routine back with all it
  /// knows about it. Completes with whether it is gone.
  Future<bool> deleteRoutine(RoutineEntry entry) async {
    final words = context.words;
    final routine = _latest(entry);
    final sure = await showFcConfirm(
      context,
      title: words.routinesDeleteTitle(routine.name),
      message: words.routinesDeleteText,
      confirm: words.appDelete,
      destructive: true,
    );
    if (!sure || !mounted) return false;
    return act(
      () => entry.machine.routines!.delete(routine),
      key: 'delete ${entry.key}',
      done: words.routinesDeleted(routine.name),
    );
  }

  void editRoutine(RoutineEntry entry) => context.cover(
    RoutineCover(
      machineId: entry.routine.machineId,
      routineId: entry.routine.id,
    ),
  );

  /// The entries of a menu about [entry], without what cannot be done.
  List<FcAction> routineMenu(RoutineEntry entry) {
    final words = context.words;
    final routine = entry.routine;
    final canChange = changesRoutines(entry.machine);
    return [
      FcAction(
        label: words.routinesRunNow,
        icon: FcIcon.play,
        onSelected: () => runRoutine(entry),
      ),
      if (canChange && routine.canEdit)
        FcAction(
          label: words.appEdit,
          icon: FcIcon.edit,
          onSelected: () => editRoutine(entry),
        ),
      if (canChange && !routine.isDone && !isByHand(routine.timing))
        FcAction(
          label: routine.isEnabled ? words.routinesPause : words.routinesResume,
          icon: routine.isEnabled ? FcIcon.pause : FcIcon.play,
          onSelected: () =>
              setRoutineEnabled(entry, enabled: !routine.isEnabled),
        ),
      if (canChange)
        FcAction(
          label: words.appDelete,
          icon: FcIcon.delete,
          destructive: true,
          section: 1,
          onSelected: () => deleteRoutine(entry),
        ),
    ];
  }

  /// The routine as the machine says it is now.
  Routine _latest(RoutineEntry entry) =>
      entry.machine.routines!.all.value
          .where(
            (routine) =>
                routine.id == entry.routine.id &&
                routine.agentId == entry.routine.agentId,
          )
          .firstOrNull ??
      entry.routine;
}
