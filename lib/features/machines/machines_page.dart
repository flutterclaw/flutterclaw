import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/look/machines.dart';
import '../../app/navigation/app_navigator.dart';
import '../../app/parts/faces.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';
import '../this_phone/parts/phone_state.dart';
import 'parts/machine_state.dart';
import 'parts/remove.dart';
import 'parts/rename.dart';

/// All machines the app knows.
class MachinesPage extends ConsumerWidget {
  const MachinesPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final others = [
      for (final machine in ref.watch(fleetProvider).machines.watch(context))
        if (machine.kind != MachineKind.phone) machine,
    ];
    final page = context;
    void add() => context.cover(const AddMachineCover());
    return FcPage(
      title: words.machinesTitle,
      grouped: true,
      // Without other machines, the page itself has the button.
      primaryAction: others.isEmpty
          ? null
          : FcBarItem(
              id: 'add',
              label: words.linkAddMachine,
              icon: FcIcon.add,
              onPressed: add,
            ),
      slivers: [
        const SliverToBoxAdapter(child: _PhoneRow()),
        if (others.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: FcEmpty(
              icon: FcIcon.computer,
              title: words.machinesNone,
              text: words.machinesNoneWhy,
              action: words.linkAddMachine,
              onAction: add,
            ),
          )
        else
          FcSliverSection(
            header: words.machinesOthers,
            itemCount: others.length,
            findChildIndexCallback: (key) {
              final index = others.indexWhere(
                (machine) => key == ValueKey(machine.id),
              );
              return index < 0 ? null : index;
            },
            itemBuilder: (context, index) => _MachineRow(
              others[index],
              place: index,
              count: others.length,
              key: ValueKey(others[index].id),
              // The page is still there when the row no longer is.
              onRemove: () => unawaited(
                removeMachine(page, ref.read(fleetProvider), others[index]),
              ),
            ),
          ),
      ],
    );
  }
}

class _PhoneRow extends ConsumerWidget {
  const _PhoneRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final state = PhoneLook.watch(context, ref);
    final agents = [
      for (final machine in ref.watch(fleetProvider).machines.watch(context))
        if (machine.kind == MachineKind.phone)
          ...machine.agents.all.watch(context),
    ];
    return FcSection(
      children: [
        FcRow(
          icon: FcIcon.phone,
          iconTile: true,
          title: words.appThisPhone,
          subtitle: [
            state.label,
            if (state.isReady) words.machinesAgents(agents.length),
          ].join(' · '),
          subtitleTone: state.tone,
          trailing: state.isReady ? _facesOf(context, agents) : null,
          selected: context.showsBeside(const ThisPhoneSpot()),
          onTap: () => context.open(const ThisPhoneSpot()),
        ),
      ],
    );
  }
}

class _MachineRow extends ConsumerWidget {
  const _MachineRow(
    this.machine, {
    required this.place,
    required this.count,
    required this.onRemove,
    super.key,
  });

  final Machine machine;

  /// Among the [count] machines of the list.
  final int place;
  final int count;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final fleet = ref.watch(fleetProvider);
    final state = MachineState.watch(context, machine);
    final info = machine.info.watch(context);
    final program = switch (info.version) {
      final version? => words.machinesProgram(
        machine.kind.programName ?? '',
        version,
      ),
      null => machine.kind.programName ?? '',
    };
    final spot = MachineSpot(machine.id);
    void open() => context.open(spot);
    void move(int by) {
      final at = fleet.machines.value.indexOf(machine);
      if (at >= 0) fleet.move(machine.id, at + by);
    }

    final remove = FcAction(
      label: words.appRemove,
      icon: FcIcon.delete,
      destructive: true,
      section: 1,
      onSelected: onRemove,
    );
    return FcSwipe(
      trailing: [remove],
      child: FcRow(
        icon: machine.kind.icon,
        iconTone: state.isInTheWay ? state.tone : null,
        iconTile: true,
        title: info.name,
        subtitle: [state.label, if (!state.isInTheWay) program].join(' · '),
        subtitleTone: state.tone,
        trailing: state.isInTheWay
            ? null
            : _facesOf(context, machine.agents.all.watch(context)),
        selected: context.showsBeside(spot),
        onTap: open,
        menu: [
          FcAction(
            label: words.appRename,
            icon: FcIcon.edit,
            onSelected: () => unawaited(renameMachine(context, fleet, machine)),
          ),
          if (place > 0)
            FcAction(
              label: words.machinesUp,
              icon: FcIcon.up,
              onSelected: () => move(-1),
            ),
          if (place < count - 1)
            FcAction(
              label: words.machinesDown,
              icon: FcIcon.down,
              onSelected: () => move(1),
            ),
          remove,
        ],
      ),
    );
  }
}

/// Who lives there. Next to large text a name would get no room.
Widget? _facesOf(BuildContext context, List<AgentSummary> agents) =>
    agents.isEmpty || MediaQuery.textScalerOf(context).scale(10) > 15
    ? null
    : Faces(agents, ground: context.colors.card, size: 32);
