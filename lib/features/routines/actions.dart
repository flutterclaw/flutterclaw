import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../words/words.dart';
import 'groups.dart';
import 'support.dart';

/// What can be done with a routine, the same in the list and on its page.
///
/// Every action says when it failed, and a second tap does nothing while the
/// first is at work.
mixin RoutineActing<W extends StatefulWidget> on State<W>, Acting<W> {
  bool isSwitching(RoutineEntry entry) => isBusy('switch ${entry.key}');
  bool isStarting(RoutineEntry entry) => isBusy('run ${entry.key}');
  bool isStopping(RoutineEntry entry) => isBusy('stop ${entry.key}');

  /// Pauses or resumes. Either can be taken back from the notice.
  Future<void> setRoutineEnabled(
    RoutineEntry entry, {
    required bool enabled,
    bool undoable = true,
  }) async {
    final book = entry.machine.routines!;
    final routine = latestOf(entry);
    final done = await act(
      () => book.setEnabled(routine, enabled: enabled),
      key: 'switch ${entry.key}',
    );
    if (!done || !mounted) return;
    FcHaptics.toggled();
    if (!undoable) return;
    final words = context.words;
    // The notice can outlive the page.
    final after = lastingContext(context);
    showFcNotice(
      context,
      enabled
          ? words.routinesResumedNotice(routine.name)
          : words.routinesPausedNotice(routine.name),
      action: words.appUndo,
      onAction: () => attempt(
        after,
        () => book.setEnabled(latestOf(entry), enabled: !enabled),
      ),
    );
  }

  Future<void> runRoutine(RoutineEntry entry) async {
    final routine = latestOf(entry);
    await act(
      () => entry.machine.routines!.run(routine),
      key: 'run ${entry.key}',
      done: context.words.routinesStarted(routine.name),
    );
  }

  /// Ends the run in progress.
  Future<void> stopRoutine(RoutineEntry entry) async {
    final routine = latestOf(entry);
    final words = context.words;
    var wasRunning = false;
    final done = await act(
      () async => wasRunning = await entry.machine.routines!.stop(routine),
      key: 'stop ${entry.key}',
    );
    if (!done || !mounted) return;
    showFcNotice(
      context,
      wasRunning
          ? words.routinesStopped(routine.name)
          : words.routinesStoppedLate(routine.name),
    );
  }

  /// Takes it away at once. It is deleted when the notice with the way back is
  /// gone, because a machine cannot bring a routine back with all it knows about
  /// it.
  void deleteRoutine(RoutineEntry entry) {
    final words = context.words;
    // The page may be gone by the time it turns out that it did not work.
    final notices = FcNotices.of(context);
    final routine = latestOf(entry);
    final removal = entry.machine.routines!.remove(routine);
    AppLifecycleListener? life;
    Future<void> finish() async {
      life?.dispose();
      life = null;
      try {
        await removal.finish();
      } on Exception catch (error, trace) {
        FcHaptics.failed();
        notices.show(
          words.routinesNotDeleted(
            routine.name,
            words.trouble(troubleOf(error, trace)),
          ),
        );
      }
    }

    // The system may end the app while nobody sees it.
    life = AppLifecycleListener(onHide: finish);
    notices.show(
      words.routinesDeleted(routine.name),
      icon: FcIcon.delete,
      action: words.appUndo,
      onAction: removal.undo,
      onGone: finish,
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
      if (canStop(entry.machine, routine))
        FcAction(
          label: words.routinesStop,
          icon: FcIcon.stop,
          onSelected: () => stopRoutine(entry),
        )
      else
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
      if (canChange && !routine.isDone && routine.timing is! RunByHand)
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
}

/// The routine as the machine says it is now.
Routine latestOf(RoutineEntry entry) =>
    entry.machine.routines!.all.value
        .where(
          (routine) =>
              routine.id == entry.routine.id &&
              routine.agentId == entry.routine.agentId,
        )
        .firstOrNull ??
    entry.routine;
