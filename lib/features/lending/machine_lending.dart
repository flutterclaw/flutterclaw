import 'dart:async';

import 'package:fc_client/fc_client.dart' show AgentSummary, Machine;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/agent_look.dart';
import '../../app/look/machines.dart';
import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';
import 'borrowers.dart';
import 'lending_obstacle.dart';
import 'lending_watch.dart';

/// Whether [machine] may use this phone at all, and what its agents may use if
/// it may.
class MachineLending extends ConsumerStatefulWidget {
  const MachineLending(this.machine, {required this.header, super.key});

  final Machine machine;
  final String header;

  @override
  ConsumerState<MachineLending> createState() => _MachineLendingState();
}

class _MachineLendingState extends ConsumerState<MachineLending>
    with Acting<MachineLending> {
  @override
  Widget build(BuildContext context) => LendingWatch(
    book: ref.watch(lendingProvider).book,
    phone: ref.watch(phoneProvider),
    builder: _section,
  );

  Widget _section(BuildContext context) {
    final words = context.words;
    final machine = widget.machine;
    final book = ref.watch(lendingProvider).book;
    final isLent = book.isLent(machine.id);
    final section = FcSection(
      header: widget.header,
      footer: isLent
          ? words.lendingLentNoteOf(machine.kind)
          : words.lendingNotLent(machine.nameWithin(context)),
      children: [
        FcSwitchRow(
          icon: FcIcon.phone,
          title: words.lendingLend,
          value: isLent,
          busy: isBusy(),
          onChanged: (on) => unawaited(
            act(() => on ? book.lend(machine.id) : book.takeBack(machine.id)),
          ),
        ),
        if (isLent)
          if (machine.tellsWhoAsks)
            for (final agent in _agents(context))
              _row(
                context,
                agent.id,
                leading: OrbOf(agent, size: FcSpace.x8),
                title: agent.name,
              )
          else
            _row(
              context,
              everyAgent,
              icon: machine.kind.icon,
              title: words.lendingEveryAgent,
            ),
      ],
    );
    return SoftSize(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [section, LendingObstacle(machine)],
      ),
    );
  }

  /// The agents of the machine, and those it no longer lists but about whom
  /// something was decided.
  List<AgentSummary> _agents(BuildContext context) {
    final machine = widget.machine;
    final listed = machine.agents.all.watch(context);
    return [
      ...listed,
      for (final id in ref.read(lendingProvider).book.agentsOf(machine.id))
        if (!listed.any((agent) => agent.id == id))
          AgentSummary(machineId: machine.id, id: id, name: id),
    ];
  }

  Widget _row(
    BuildContext context,
    String agentId, {
    required String title,
    Widget? leading,
    FcIcon? icon,
  }) {
    final machine = widget.machine;
    final spot = LendingToSpot(machine.id, agentId);
    return FcRow(
      key: ValueKey(agentId),
      leading: leading,
      icon: icon,
      title: title,
      subtitle: context.words.lendingSummary(
        machine.kind,
        ref.read(lendingProvider).book.rulesOf(machine.borrower(agentId)),
        ref.read(phoneProvider),
      ),
      selected: context.showsBeside(spot),
      onTap: () => context.open(spot),
    );
  }
}
