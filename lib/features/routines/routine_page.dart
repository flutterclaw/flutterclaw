import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/agent_look.dart';
import '../../app/look/machines.dart';
import '../../app/look/tool_names.dart';
import '../../app/look/tool_rules.dart';
import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/link_strip.dart';
import '../../app/parts/timely.dart';
import '../../app/services/app_services.dart';
import '../../app/state/link_mood.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'actions.dart';
import 'clock_place.dart';
import 'delivery.dart';
import 'groups.dart';
import 'loads.dart';
import 'may/may_tool.dart';
import 'result/failure_card.dart';
import 'result/last_runs.dart';
import 'result/result_section.dart';
import 'routine_header.dart';
import 'routine_history.dart';
import 'support.dart';
import 'trigger_section.dart';
import 'upcoming_section.dart';

/// One routine and its last runs.
class RoutinePage extends ConsumerStatefulWidget {
  const RoutinePage({
    required this.machineId,
    required this.routineId,
    super.key,
  });

  final String machineId;
  final String routineId;

  @override
  ConsumerState<RoutinePage> createState() => _RoutinePageState();
}

class _RoutinePageState extends ConsumerState<RoutinePage>
    with Acting, RoutineActing {
  final _loads = RoutineLoads();
  final _runs = LastRuns();

  /// What the page still shows while it closes.
  Routine? _deleted;

  /// The run whose results count as seen.
  DateTime? _read;

  @override
  void dispose() {
    _loads.dispose();
    super.dispose();
  }

  /// Who looks at this page sees what the runs brought. The runs are read first,
  /// so that the history still says which ones are new.
  Future<void> _markRead(Machine machine, Routine routine) async {
    if (routine.unreadCount == 0 || _read == routine.lastRunAt) return;
    _read = routine.lastRunAt;
    try {
      await _runs.of(machine, routine);
      if (mounted) await machine.routines!.markRead(routine);
    } on Trouble {
      // It stays new. The page says already when the machine is away.
    }
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final machine = ref
        .watch(fleetProvider)
        .machines
        .watch(context)
        .where((machine) => machine.id == widget.machineId)
        .firstOrNull;
    if (machine == null) return _gone(context);
    machine.info.watch(context);
    if (!runsRoutines(machine)) return _gone(context);
    final routine =
        machine.routines!.all
            .watch(context)
            .where((routine) => routine.id == widget.routineId)
            .firstOrNull ??
        _deleted;
    if (routine == null) {
      _loads.ensure(machine);
      final mood = ref.watch(linkMoodProvider(machine.id)).watch(context);
      return ListenableBuilder(
        listenable: _loads,
        builder: (context, _) {
          final isPending = _loads.isPending(machine);
          if (isPending && !mood.isAway) return _waiting;
          return isPending || _loads.hasFailed(machine)
              ? _unread(context, machine, isAway: mood.isAway)
              : _gone(context);
        },
      );
    }
    unawaited(_markRead(machine, routine));
    final entry = RoutineEntry(machine, routine);
    final canChange = changesRoutines(machine);
    final agent = agentOf(context, machine, routine.agentId);
    final now = ref.watch(nowProvider);
    final place = ClockPlace(
      machine,
      machine.routines!.all.value,
      timeZone: switch (routine.timing) {
        RunByCron(:final timeZone) => timeZone,
        _ => null,
      },
      isAndroid: ref.watch(factsProvider).isAndroid,
    );
    final hasFailed =
        routine.lastResult == RoutineResult.failed && !routine.isDone;
    return FcPage(
      title: routine.name,
      subtitle: linkSubtitle(context, ref, machine),
      grouped: true,
      items: [
        if (canChange && routine.canEdit)
          FcBarItem(
            id: 'edit-routine',
            label: words.appEdit,
            icon: FcIcon.edit,
            onPressed: () => editRoutine(entry),
          ),
      ],
      onRefresh: () async {
        await _loads.read(machine);
        if (mounted) setState(_runs.forget);
      },
      slivers: [
        SliverToBoxAdapter(
          child: RoutineHeader(
            entry: entry,
            agent: agent,
            actions: this,
            place: place,
            now: now,
            failure: hasFailed
                ? FailureCard(
                    machine: machine,
                    routine: routine,
                    runs: _runs,
                    onEdit: () => editRoutine(entry),
                  )
                : null,
          ),
        ),
        SliverToBoxAdapter(
          child: ResultSection(
            machine: machine,
            routine: routine,
            runs: _runs,
            onEdit: () => editRoutine(entry),
          ),
        ),
        if (routine.prompt.isNotEmpty)
          SliverToBoxAdapter(child: _Prompt(routine.prompt)),
        if (routine.timing case RunOnEvent(:final trigger))
          SliverToBoxAdapter(
            child: TriggerSection(
              routine: routine,
              trigger: trigger,
              isOnPhone: machine.kind == MachineKind.phone,
            ),
          ),
        SliverToBoxAdapter(
          child: UpcomingSection(routine: routine, place: place, now: now),
        ),
        SliverToBoxAdapter(
          child: _Details(
            routine: routine,
            machine: machine,
            onEdit: canChange && routine.canEdit
                ? () => editRoutine(entry)
                : null,
          ),
        ),
        RoutineHistory(
          key: ValueKey(entry.key),
          machine: machine,
          routine: routine,
          runs: _runs,
        ),
        if (canChange)
          SliverToBoxAdapter(
            child: FcSection(
              children: [
                FcButtonRow(
                  label: words.routinesDeleteButton,
                  icon: FcIcon.delete,
                  destructive: true,
                  onPressed: () {
                    _deleted = routine;
                    deleteRoutine(entry);
                    context.leave();
                  },
                ),
              ],
            ),
          ),
        const SliverSafeArea(
          top: false,
          sliver: SliverToBoxAdapter(child: SizedBox(height: FcSpace.x6)),
        ),
      ],
    );
  }

  static const Widget _waiting = FcPage(
    title: '',
    grouped: true,
    child: AfterAMoment(child: FcSkeleton.rows(5)),
  );

  Widget _gone(BuildContext context) => _instead(
    FcEmpty(
      icon: FcIcon.routines,
      title: context.words.routinesGoneTitle,
      text: context.words.routinesGoneText,
    ),
  );

  /// Nobody knows whether it is still there.
  Widget _unread(
    BuildContext context,
    Machine machine, {
    required bool isAway,
  }) => _instead(
    FcEmpty(
      icon: FcIcon.offline,
      title: context.words.routinesUnread(machine.nameWithin(context)),
      action: context.words.appTryAgain,
      onAction: () => isAway ? machine.retry() : _loads.read(machine),
    ),
  );

  Widget _instead(FcEmpty said) => FcPage(
    title: '',
    grouped: true,
    child: Center(child: SingleChildScrollView(child: said)),
  );
}

/// What the agent is told, which the user or an agent has written.
class _Prompt extends StatefulWidget {
  const _Prompt(this.text);

  final String text;

  @override
  State<_Prompt> createState() => _PromptState();
}

class _PromptState extends State<_Prompt> {
  static const int _lines = 6;
  bool _isOpen = false;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final isLong =
        widget.text.length > 240 ||
        '\n'.allMatches(widget.text).length >= _lines;
    return FcSection(
      header: words.routinesWhat,
      children: [
        FcRowSurface(
          child: SoftSize(
            child: NaturalText(
              widget.text,
              maxLines: isLong && !_isOpen ? _lines : null,
              style: context.type.body,
            ),
          ),
        ),
        if (isLong)
          FcButtonRow(
            label: _isOpen ? words.routinesShowLess : words.routinesShowFull,
            onPressed: () => setState(() => _isOpen = !_isOpen),
          ),
      ],
    );
  }
}

/// Where the result goes and with which model, as far as it is not the usual.
class _Details extends ConsumerWidget {
  const _Details({
    required this.routine,
    required this.machine,
    required this.onEdit,
  });

  final Routine routine;
  final Machine machine;
  final VoidCallback? onEdit;

  /// The names of what it does without asking, whoever has allowed it: here, for
  /// the agent, or for all agents.
  Set<String> _may(BuildContext context, ThisPhone phone) {
    final words = context.words;
    phone.settings.all.watch(context);
    return {
      for (final tool in effectiveIn(
        routine,
        phone.agents.rules.watch(context),
      ))
        words.nameOfToolInRoutine(tool),
      for (final MapEntry(key: about, value: effect)
          in phone.settings.toolRules.entries)
        if (ToolRules.read(about, effect).effect == RuleEffect.allow)
          words.aboutToolRule(about),
    };
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final model = routine.model;
    final name = model == null
        ? null
        : machine.models.menu.watch(context).find(model)?.name;
    final may = machine.kind == MachineKind.phone
        ? _may(context, ref.watch(thisPhoneProvider))
        : const <String>{};
    final sites = machine.kind == MachineKind.phone
        ? sitesIn(
            routine,
            ref.watch(thisPhoneProvider).agents.rules.watch(context),
          )
        : const <String>{};
    return FcSection(
      header: words.routinesDetails,
      children: [
        FcRow(
          icon: FcIcon.send,
          title: words.routinesResultTo,
          value: words.delivery(routine.deliverTo),
        ),
        if (model != null)
          FcRow(
            icon: FcIcon.model,
            title: words.routinesModel,
            value: name ?? model,
          ),
        if (routine.repeatLimit case final limit?)
          FcRow(
            icon: FcIcon.done,
            title: words.routinesEnds,
            subtitle: routine.runCount > 0
                ? words.routinesEndsSoFar(routine.runCount)
                : null,
            value: words.routinesEndsAfter(limit),
          ),
        if (routine.lastChange case final change?)
          FcRow(
            icon: FcIcon.edit,
            title: words.routinesChanged,
            subtitle: switch (change.at) {
              final at? => When.of(context).full(at),
              null => null,
            },
            value: change.by,
          ),
        if (machine.kind == MachineKind.phone)
          FcRow(
            icon: FcIcon.approval,
            title: words.routinesMay,
            subtitle: may.isEmpty ? words.routinesMayNone : words.row([...may]),
            onTap: onEdit,
          ),
        if (sites.isNotEmpty)
          FcRow(
            icon: FcIcon.web,
            title: words.routinesSites,
            subtitle: words.row([
              for (final site in sites) words.revealed(site),
            ]),
            onTap: onEdit,
          ),
      ],
    );
  }
}
