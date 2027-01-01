import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/look/machines.dart';
import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/home_bar.dart';
import '../../app/parts/machine_switch.dart';
import '../../app/parts/timely.dart';
import '../../app/services/app_services.dart';
import '../../app/state/link_mood.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';
import 'actions.dart';
import 'attention_section.dart';
import 'examples.dart';
import 'groups.dart';
import 'loads.dart';
import 'reminder_list.dart';
import 'reminders_section.dart';
import 'routine_row.dart';
import 'seed.dart';
import 'support.dart';

/// What agents do by themselves.
class RoutinesPage extends ConsumerStatefulWidget {
  const RoutinesPage({super.key});

  @override
  ConsumerState<RoutinesPage> createState() => _RoutinesPageState();
}

class _RoutinesPageState extends ConsumerState<RoutinesPage>
    with Acting, RoutineActing {
  final _loads = RoutineLoads();
  late final _reminders = ReminderList(
    ref.read(phoneProvider),
    ref.read(thisPhoneProvider),
  );
  bool _showsFinished = false;

  @override
  void dispose() {
    _loads.dispose();
    _reminders.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final which = MachineSwitch.watch(context, ref);
    final machines = [
      for (final machine in which.machines)
        if (_runs(context, machine)) machine,
    ];
    final entries = [
      for (final machine in machines)
        for (final routine in machine.routines!.all.watch(context))
          RoutineEntry(machine, routine),
    ];
    machines.forEach(_loads.ensure);
    final canCreate = machines.any(changesRoutines);
    void create() => context.cover(RoutineCover(machineId: which.chosen?.id));
    final bar = HomeBar.of(context);
    return FcPage(
      title: words.appRoutines,
      subtitle: which.subtitle,
      titleMenu: which.menu,
      largeTitle: true,
      grouped: true,
      leading: bar.leading,
      items: bar.items,
      primaryAction: canCreate
          ? FcBarItem(
              id: 'new-routine',
              label: words.routinesNew,
              icon: FcIcon.add,
              onPressed: create,
            )
          : null,
      onRefresh: machines.isEmpty
          ? null
          : () => Future.wait([
              for (final machine in machines) _loads.read(machine),
              _reminders.read(),
            ]),
      slivers: [
        if (machines.isEmpty)
          SliverFillRemaining(hasScrollBody: false, child: _Unable(which))
        else
          ListenableBuilder(
            listenable: Listenable.merge([_loads, _reminders]),
            builder: (context, _) =>
                _content(context, which, machines, entries),
          ),
        const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
      ],
    );
  }

  bool _runs(BuildContext context, Machine machine) {
    machine.info.watch(context);
    return runsRoutines(machine);
  }

  Widget _content(
    BuildContext context,
    MachineSwitch which,
    List<Machine> machines,
    List<RoutineEntry> entries,
  ) {
    final words = context.words;
    final groups = RoutineGroups.of(entries);
    final away = <Machine>[];
    final unread = <Machine>[];
    var isWaiting = false;
    for (final machine in machines) {
      if (ref.watch(linkMoodProvider(machine.id)).watch(context).isAway) {
        away.add(machine);
      } else if (_loads.isPending(machine)) {
        isWaiting = true;
      } else if (_loads.hasFailed(machine) &&
          !entries.any((entry) => entry.machine == machine)) {
        unread.add(machine);
      }
    }
    // Only this phone keeps them.
    final showsReminders =
        _reminders.all.isNotEmpty &&
        machines.any((machine) => machine.kind == MachineKind.phone);
    final shared = RowContext(
      actions: this,
      now: ref.watch(nowProvider),
      showsMachine: ref.watch(fleetProvider).machines.value.length > 1,
      open: (entry) =>
          context.open(RoutineSpot(entry.routine.machineId, entry.routine.id)),
      isOpen: (entry) => context.showsBeside(
        RoutineSpot(entry.routine.machineId, entry.routine.id),
      ),
    );
    return FcSliverGroup(
      slivers: [
        for (final machine in away)
          SliverToBoxAdapter(
            child: _Note(
              tone: FcTone.neutral,
              text: words.routinesStale(machine.nameIn(context)),
              onRetry: machine.retry,
            ),
          ),
        for (final machine in unread)
          SliverToBoxAdapter(
            child: _Note(
              tone: FcTone.danger,
              text: words.routinesUnread(machine.nameWithin(context)),
              onRetry: () => _loads.read(machine),
            ),
          ),
        if (showsReminders)
          SliverToBoxAdapter(child: RemindersSection(_reminders)),
        if (groups.isEmpty && isWaiting)
          const SliverToBoxAdapter(
            child: AfterAMoment(child: FcSkeleton.rows(4)),
          )
        else if (groups.isEmpty) ...[
          if (away.length + unread.length < machines.length)
            ..._empty(context, which, machines, isAlone: !showsReminders),
        ] else ...[
          ..._groups(context, groups, shared),
          if (machines.any(changesRoutines))
            SliverToBoxAdapter(
              child: FcSection(
                children: [
                  FcRow(
                    icon: FcIcon.routines,
                    title: words.routinesMoreIdeas,
                    // They are below the empty field for the task.
                    onTap: () => context.cover(
                      RoutineCover(machineId: which.chosen?.id),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ],
    );
  }

  List<Widget> _empty(
    BuildContext context,
    MachineSwitch which,
    List<Machine> machines, {
    required bool isAlone,
  }) {
    final words = context.words;
    final phone = machines
        .where((machine) => machine.kind == MachineKind.phone)
        .firstOrNull;
    return [
      if (isAlone)
        SliverToBoxAdapter(
          child: FcEmpty(
            icon: FcIcon.routines,
            title: words.routinesEmptyTitle,
            text: words.routinesEmptyText,
          ),
        ),
      if (machines.any(changesRoutines))
        SliverToBoxAdapter(
          child: RoutineExamples(
            isPhone: phone != null,
            onChosen: (seed) {
              ref.read(routineSeedProvider).leave(seed);
              // Only this phone can wait for something.
              final machine = seed.isForPhone ? phone : which.chosen;
              context.cover(RoutineCover(machineId: machine?.id));
            },
          ),
        ),
    ];
  }

  List<Widget> _groups(
    BuildContext context,
    RoutineGroups groups,
    RowContext shared,
  ) {
    final words = context.words;
    Widget section(
      List<RoutineEntry> entries, {
      String? header,
      Widget? first,
    }) {
      final lead = first == null ? 0 : 1;
      return FcSliverSection(
        header: header,
        itemCount: entries.length + lead,
        findChildIndexCallback: (key) {
          final at = entries.indexWhere((entry) => key == ValueKey(entry.key));
          return at < 0 ? null : at + lead;
        },
        itemBuilder: (context, index) {
          if (index < lead) return first!;
          final entry = entries[index - lead];
          return RoutineRow(entry, shared, key: ValueKey(entry.key));
        },
      );
    }

    return [
      for (final (index, entry) in groups.attention.indexed)
        SliverToBoxAdapter(
          key: ValueKey('attention ${entry.key}'),
          child: AttentionSection(
            entry,
            shared,
            header: index == 0 ? words.routinesAttention : null,
          ),
        ),
      if (groups.scheduled.isNotEmpty)
        section(groups.scheduled, header: words.routinesScheduled),
      if (groups.byHand.isNotEmpty)
        section(groups.byHand, header: words.routinesByHandGroup),
      if (groups.paused.isNotEmpty)
        section(groups.paused, header: words.routinesPaused),
      if (groups.finished.isNotEmpty)
        section(
          _showsFinished ? groups.finished : const [],
          first: FcRow(
            title: words.routinesFinished,
            value: words.number(groups.finished.length),
            trailing: FcRowArrow.fold(isOpen: _showsFinished),
            disclosure: false,
            onTap: () => setState(() => _showsFinished = !_showsFinished),
          ),
        ),
    ];
  }
}

/// A line about a machine whose routines are old or missing.
class _Note extends StatelessWidget {
  const _Note({required this.tone, required this.text, required this.onRetry});

  final FcTone tone;
  final String text;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsetsDirectional.fromSTEB(
      FcWidth.of(context).margin,
      FcSpace.x3,
      FcWidth.of(context).margin,
      0,
    ),
    child: FcBanner(
      tone: tone,
      icon: FcIcon.offline,
      text: text,
      action: context.words.appTryAgain,
      onAction: onRetry,
    ),
  );
}

/// The chosen machine has no routines.
class _Unable extends ConsumerWidget {
  const _Unable(this.which);

  final MachineSwitch which;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final chosen = which.chosen;
    return Center(
      child: chosen == null
          ? FcEmpty(icon: FcIcon.routines, title: words.routinesNoAgent)
          : FcEmpty(
              icon: FcIcon.routines,
              title: words.routinesUnable(chosen.nameIn(context)),
              action: words.routinesShowAll,
              onAction: () =>
                  ref.read(preferencesProvider).machine.value = null,
            ),
    );
  }
}
