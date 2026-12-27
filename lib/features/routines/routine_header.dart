import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/look/machines.dart';
import '../../app/parts/timely.dart';
import '../../words/words.dart';
import 'actions.dart';
import 'agent_orb.dart';
import 'clock_place.dart';
import 'facts.dart';
import 'groups.dart';
import 'schedule_words.dart';
import 'support.dart';
import 'upcoming.dart';

/// The top of the page of a routine: who does it and when, the two things to do
/// about it, and what is unusual.
class RoutineHeader extends StatelessWidget {
  const RoutineHeader({
    required this.entry,
    required this.agent,
    required this.actions,
    required this.place,
    required this.now,
    this.failure,
    super.key,
  });

  final RoutineEntry entry;
  final AgentSummary? agent;
  final RoutineActing<StatefulWidget> actions;
  final ClockPlace place;
  final DateTime Function() now;

  /// Why the last run failed, when it did.
  final Widget? failure;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final routine = entry.routine;
    final machine = entry.machine;
    final canChange = changesRoutines(machine);
    final name = agent?.name ?? routine.agentId;
    final margin = FcWidth.of(context).margin;
    final hasFailed = failure != null;
    final note = !canChange
        ? words.routinesLocked(machine.nameWithin(context))
        : !routine.canEdit
        ? words.routinesLimited(machine.nameWithin(context))
        : null;
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(margin, FcSpace.x4, margin, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: FcSpace.x4,
        children: [
          Column(
            spacing: FcSpace.x2,
            children: [
              ExcludeSemantics(
                child: RoutineOrb(
                  agent: agent,
                  agentId: routine.agentId,
                  size: FcSpace.x12 + FcSpace.x4,
                  isRunning: routine.lastResult == RoutineResult.running,
                ),
              ),
              Semantics(
                header: true,
                child: Text(
                  words.scheduleWithZone(
                    routine.timing,
                    When.of(context),
                    now(),
                  ),
                  textAlign: TextAlign.center,
                  style: context.type.title,
                ),
              ),
              Text(
                words.routinesAgentOn(name, machine.nameIn(context)),
                textAlign: TextAlign.center,
                style: context.type.callout.copyWith(
                  color: context.colors.textSecondary,
                ),
              ),
              Timely(
                staleAfter: () => staleAfter(routine.nextRunAt, now()),
                builder: (context) => _Status(
                  routine: routine,
                  now: now(),
                  // The next runs below already say when.
                  isListed: Upcoming.of(
                    routine,
                    now(),
                    place.zone,
                  ).runs.isNotEmpty,
                ),
              ),
            ],
          ),
          if (waitOf(routine, now()) case final wait?)
            FcBanner(
              tone: FcTone.info,
              icon: FcIcon.waiting,
              text: '${words.waitingMore(wait)} ${words.routinesWaitAnyway}',
            ),
          // Why it failed comes before the button that tries again.
          ?failure,
          _Buttons(
            children: [
              if (canStop(machine, routine))
                FcButton(
                  label: words.routinesStop,
                  icon: FcIcon.stop,
                  expand: true,
                  busy: actions.isStopping(entry),
                  onPressed: () => actions.stopRoutine(entry),
                )
              else
                FcButton(
                  label: hasFailed
                      ? words.routinesRunAgain
                      : words.routinesRunNow,
                  icon: hasFailed ? FcIcon.retry : FcIcon.play,
                  expand: true,
                  busy: actions.isStarting(entry),
                  onPressed: () => actions.runRoutine(entry),
                ),
              if (canChange && !routine.isDone && routine.timing is! RunByHand)
                FcButton(
                  label: routine.isEnabled
                      ? words.routinesPause
                      : words.routinesResume,
                  icon: routine.isEnabled ? FcIcon.pause : FcIcon.play,
                  kind: FcButtonKind.secondary,
                  expand: true,
                  busy: actions.isSwitching(entry),
                  onPressed: () => actions.setRoutineEnabled(
                    entry,
                    enabled: !routine.isEnabled,
                    undoable: false,
                  ),
                ),
            ],
          ),
          if (note != null) FcBanner(tone: FcTone.info, text: note),
        ],
      ),
    );
  }
}

/// The state in one line: when the next run is, or why there is none.
class _Status extends StatelessWidget {
  const _Status({
    required this.routine,
    required this.now,
    required this.isListed,
  });

  final Routine routine;
  final DateTime now;
  final bool isListed;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final (tone, text) = switch (routine) {
      Routine(lastResult: RoutineResult.running) => (
        FcTone.info,
        words.routinesRunning,
      ),
      Routine(isDone: true) => (FcTone.neutral, words.routinesDoneNote),
      _ when routine.timing is RunByHand => (FcTone.neutral, null),
      Routine(isEnabled: false) => (FcTone.neutral, words.routinesPausedNote),
      _ when isListed => (FcTone.success, null),
      _ => (
        FcTone.success,
        nextRunWords(words, When.of(context), routine.nextRunAt, now),
      ),
    };
    if (text == null) return const SizedBox.shrink();
    return FcStatus(tone: tone, label: text);
  }
}

/// Side by side, or one below the other when the words are too long for that.
class _Buttons extends StatelessWidget {
  const _Buttons({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(1) > 1.3
      ? Column(spacing: FcSpace.x2, children: children)
      : Row(
          spacing: FcSpace.x3,
          children: [for (final child in children) Expanded(child: child)],
        );
}
