import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/look/machines.dart';
import '../../app/parts/timely.dart';
import '../../words/words.dart';
import 'actions.dart';
import 'agent_orb.dart';
import 'facts.dart';
import 'groups.dart';
import 'schedule/by_hand.dart';
import 'schedule_words.dart';
import 'support.dart';

/// What the rows of the list have in common.
final class RowContext {
  const RowContext({
    required this.actions,
    required this.now,
    required this.showsMachine,
    required this.open,
    required this.isOpen,
  });

  final RoutineActing<StatefulWidget> actions;
  final DateTime Function() now;

  /// Whether rows say on which machine their agent lives.
  final bool showsMachine;
  final void Function(RoutineEntry entry) open;

  /// Whether the page of this one stands next to the list.
  final bool Function(RoutineEntry entry) isOpen;
}

/// Who runs it: "Molty", or with the machine "Rune · Studio Mac".
String agentLine(
  BuildContext context,
  RoutineEntry entry, {
  required bool showsMachine,
}) {
  final agentId = entry.routine.agentId;
  final name = agentOf(context, entry.machine, agentId)?.name ?? agentId;
  return showsMachine && entry.machine.kind != MachineKind.phone
      ? context.words.routinesAgentOn(name, entry.machine.nameIn(context))
      : name;
}

/// What a row says under its name: the schedule, who runs it and when it is
/// next, each on a line of its own where they would not fit on one.
String routineLines(
  BuildContext context,
  RoutineEntry entry,
  DateTime now, {
  required bool showsMachine,
}) {
  final words = context.words;
  final routine = entry.routine;
  final when = When.of(context);
  final who = agentLine(context, entry, showsMachine: showsMachine);
  final facts = routineFacts(words, when, routine, now);
  final isLong = showsMachine && entry.machine.kind != MachineKind.phone;
  return [
    words.scheduleWithZone(routine.timing, when, now),
    if (facts == null)
      who
    else if (isLong) ...[
      who,
      facts,
    ] else
      words.routinesFacts(who, facts),
  ].join('\n');
}

/// One routine: who does it, what it is called, when, and how it went. A switch
/// pauses it, and swiping or holding offers the rest.
class RoutineRow extends StatelessWidget {
  const RoutineRow(this.entry, this.shared, {super.key});

  final RoutineEntry entry;
  final RowContext shared;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final routine = entry.routine;
    final actions = shared.actions;
    final canChange = changesRoutines(entry.machine);
    final menu = actions.routineMenu(entry);
    FcAction? action(String label) =>
        menu.where((action) => action.label == label).firstOrNull;
    return Timely(
      staleAfter: () => staleAfter(routine.nextRunAt, shared.now()),
      builder: (context) {
        return FcSwipe(
          leading: [?action(words.routinesRunNow)],
          trailing: [
            ?action(words.appDelete),
            ?action(
              routine.isEnabled ? words.routinesPause : words.routinesResume,
            ),
          ],
          child: FcRow(
            leading: RoutineOrb(
              agent: agentOf(context, entry.machine, routine.agentId),
              agentId: routine.agentId,
              isRunning: routine.lastResult == RoutineResult.running,
            ),
            title: routine.name,
            maxTitleLines: 2,
            subtitle: routineLines(
              context,
              entry,
              shared.now(),
              showsMachine: shared.showsMachine,
            ),
            trailing: isByHand(routine.timing) && !routine.isDone
                ? FcIconButton(
                    icon: FcIcon.play,
                    label: words.routinesStart(routine.name),
                    busy: actions.isStarting(entry),
                    onPressed: () => actions.runRoutine(entry),
                  )
                : canChange && !routine.isDone
                ? FcSwitch(
                    label: words.routinesSwitch(routine.name),
                    value: routine.isEnabled,
                    onChanged: actions.isSwitching(entry)
                        ? null
                        : (value) =>
                              actions.setRoutineEnabled(entry, enabled: value),
                  )
                : null,
            busy: actions.isDeleting(entry),
            disclosure: false,
            selected: shared.isOpen(entry),
            onTap: () => shared.open(entry),
            menu: menu,
          ),
        );
      },
    );
  }
}

/// A routine whose last run failed: why, and the one thing to try.
class AttentionSection extends StatelessWidget {
  const AttentionSection(this.entry, this.shared, {this.header, super.key});

  final RoutineEntry entry;
  final RowContext shared;
  final String? header;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final routine = entry.routine;
    final actions = shared.actions;
    final danger = context.colors.tone(FcTone.danger);
    return FcSection(
      header: header,
      children: [
        FcRow(
          leading: RoutineOrb(
            agent: agentOf(context, entry.machine, routine.agentId),
            agentId: routine.agentId,
          ),
          title: routine.name,
          maxTitleLines: 2,
          subtitle: words.routinesFacts(
            words.scheduleWithZone(
              routine.timing,
              When.of(context),
              shared.now(),
            ),
            agentLine(context, entry, showsMachine: shared.showsMachine),
          ),
          disclosure: context.fc.isApple,
          selected: shared.isOpen(entry),
          onTap: () => shared.open(entry),
          menu: actions.routineMenu(entry),
        ),
        FcRowSurface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: FcSpace.x3,
            children: [
              MergeSemantics(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: FcSpace.x2,
                  children: [
                    FcIconView(
                      FcIcon.failed,
                      size: FcSpace.x5,
                      color: danger.ink,
                      label: words.routinesLastFailed,
                    ),
                    Expanded(
                      child: Text(
                        routine.lastError ?? words.routinesLastFailed,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: context.type.callout.copyWith(color: danger.ink),
                      ),
                    ),
                  ],
                ),
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: FcButton(
                  label: words.routinesRunAgain,
                  icon: FcIcon.retry,
                  kind: FcButtonKind.secondary,
                  size: FcButtonSize.small,
                  busy: actions.isStarting(entry),
                  onPressed: () => actions.runRoutine(entry),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
