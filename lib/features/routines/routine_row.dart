import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/agent_look.dart';
import '../../app/look/machines.dart';
import '../../app/parts/timely.dart';
import '../../words/words.dart';
import 'actions.dart';
import 'facts.dart';
import 'groups.dart';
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
  final name = agentOf(context, entry.machine, agentId).name;
  return showsMachine && entry.machine.kind != MachineKind.phone
      ? context.words.routinesAgentOn(name, entry.machine.nameIn(context))
      : name;
}

/// What a row says under its name: the schedule, and below it who runs it and
/// when it is next. On which machine is on its page.
String routineLines(BuildContext context, RoutineEntry entry, DateTime now) {
  final words = context.words;
  final routine = entry.routine;
  final when = When.of(context);
  final who = agentLine(context, entry, showsMachine: false);
  final facts = routineFacts(words, when, routine, now);
  return [
    words.scheduleWithZone(routine.timing, when, now),
    if (facts == null) who else words.routinesFacts(who, facts),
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
          leading: [?action(words.routinesRunNow), ?action(words.routinesStop)],
          trailing: [
            ?action(words.appDelete),
            ?action(
              routine.isEnabled ? words.routinesPause : words.routinesResume,
            ),
          ],
          child: FcRow(
            leading: OrbOf(
              agentOf(context, entry.machine, routine.agentId),
              state: routine.lastResult == RoutineResult.running
                  ? OrbState.working
                  : OrbState.idle,
            ),
            title: routine.name,
            maxTitleLines: 2,
            subtitle: routineLines(context, entry, shared.now()),
            trailing: routine.timing is RunByHand && !routine.isDone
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
