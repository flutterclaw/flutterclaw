import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart' show TextCapitalization;
import 'package:flutter/widgets.dart';

import '../../app/agent_look.dart' hide agentOf;
import '../../app/look/machines.dart';
import '../../app/parts/agent_sheet.dart';
import '../../app/parts/model_sheet.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';
import 'agent_orb.dart';
import 'delivery.dart';
import 'form.dart';
import 'support.dart';
import 'when/value_sheet.dart';

/// Everything about a routine that has a sensible choice already: folded, with
/// what was chosen in one line.
class MoreSection extends ConsumerStatefulWidget {
  const MoreSection({
    required this.form,
    required this.machine,
    required this.name,
    required this.onChanged,
    super.key,
  });

  final RoutineForm form;
  final Machine machine;
  final TextEditingController name;
  final ValueChanged<RoutineForm> onChanged;

  @override
  ConsumerState<MoreSection> createState() => _MoreSectionState();
}

class _MoreSectionState extends ConsumerState<MoreSection> {
  bool _isOpen = false;

  RoutineForm get _form => widget.form;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final machine = widget.machine;
    final agent = agentOf(context, machine, _form.agentId!);
    final agentName = agent?.name ?? _form.agentId!;
    final model = _form.model;
    final modelName = model == null
        ? words.routinesUsualModel
        : machine.models.menu
                  .watch(context)
                  .options
                  .where((option) => option.id == model)
                  .firstOrNull
                  ?.name ??
              model;
    // A routine keeps its agent, except where the machine can move it.
    final canMove =
        _form.original == null || machine.kind == MachineKind.openClaw;
    return FcSection(
      children: [
        FcRow(
          title: words.routinesMore,
          subtitle: _isOpen
              ? null
              : words.routinesFacts(agentName, words.delivery(_form.deliverTo)),
          trailing: FcIconView(
            _isOpen ? FcIcon.up : FcIcon.down,
            color: context.colors.textSecondary,
            label: _isOpen ? context.strings.collapse : context.strings.expand,
          ),
          disclosure: false,
          onTap: () => setState(() => _isOpen = !_isOpen),
        ),
        if (_isOpen) ...[
          FcRow(
            leading: agent == null ? null : OrbOf(agent, size: 32),
            title: words.routinesAgent,
            value: agentName,
            onTap: canMove ? () => _chooseAgent(agent) : null,
          ),
          FcRow(
            icon: FcIcon.model,
            title: words.routinesModel,
            value: modelName,
            onTap: () => showModelSheet(
              context,
              machine: machine,
              agentId: _form.agentId,
              modelId: model,
              onModel: (option) =>
                  widget.onChanged(_form.copyWith(model: () => option.id)),
              onUsual: () =>
                  widget.onChanged(_form.copyWith(model: () => null)),
            ),
          ),
          _delivery(context),
          if (_form.canEnd && machine.routines!.canLimitRuns) _end(context),
          FcFieldRow(
            label: words.routinesName,
            controller: widget.name,
            hint: RoutineForm.suggestedName(_form.prompt),
            textCapitalization: TextCapitalization.sentences,
            onChanged: (value) => widget.onChanged(_form.copyWith(name: value)),
          ),
        ],
      ],
    );
  }

  Future<void> _chooseAgent(AgentSummary? chosen) async {
    final original = _form.original;
    final agent = await showAgentSheet(
      context,
      chosen: chosen,
      where: (machine) =>
          changesRoutines(machine) &&
          (original == null || machine.id == original.machineId),
    );
    if (agent != null && mounted) {
      widget.onChanged(_form.of(agent.machineId, agent.id));
    }
  }

  /// After how many runs it is over.
  Widget _end(BuildContext context) {
    final words = context.words;
    final limit = _form.repeatLimit;
    final done = _form.original?.runCount ?? 0;
    void end(int? after) =>
        widget.onChanged(_form.copyWith(repeatLimit: () => after));
    return FcMenu(
      actions: [
        FcAction(
          label: words.routinesEndsNever,
          selected: limit == null,
          onSelected: () => end(null),
        ),
        if (limit != null)
          FcAction(
            label: words.routinesEndsAfter(limit),
            selected: true,
            onSelected: () {},
          ),
        FcAction(
          label: words.routinesEndsNumber,
          section: 1,
          onSelected: () async {
            final chosen = await chooseValue(
              context,
              title: words.routinesEndsTitle,
              // What is over already would end it at once.
              values: {
                for (final count in _ends)
                  if (count > done) count,
                ?limit,
              }.toList()..sort(),
              label: words.number,
              chosen: limit ?? 0,
            );
            if (chosen != null && mounted) end(chosen);
          },
        ),
      ],
      builder: (context, open) => FcRow(
        icon: FcIcon.done,
        title: words.routinesEnds,
        subtitle: limit != null && done > 0
            ? words.routinesEndsSoFar(done)
            : null,
        value: limit == null
            ? words.routinesEndsNever
            : words.routinesEndsAfter(limit),
        trailing: FcIconView(
          FcIcon.unfold,
          color: context.colors.textSecondary,
        ),
        disclosure: false,
        onTap: open,
      ),
    );
  }

  static const List<int> _ends = [
    ...[1, 2, 3, 4, 5, 6, 7, 10, 12, 14, 20, 21, 28, 30, 50, 100, 200],
    ...[365, 500, 1000],
  ];

  Widget _delivery(BuildContext context) {
    final words = context.words;
    final machine = widget.machine;
    final channels = machine.kind == MachineKind.phone
        ? [
            for (final channel
                in ref.watch(thisPhoneProvider).channels.all.watch(context))
              if (channel.isConfigured && channel.isEnabled) channel.id,
          ]
        : const <String>[];
    // What other routines of the machine already send to is the best guess at
    // what it can reach.
    final targets = <String>{
      ...channels,
      for (final routine in machine.routines!.all.watch(context))
        ?routine.deliverTo,
      ?_form.original?.deliverTo,
      ?_form.deliverTo,
    };
    FcAction choice(String? target, {int section = 0}) => FcAction(
      label: words.delivery(target),
      selected: target == _form.deliverTo,
      section: section,
      onSelected: () =>
          widget.onChanged(_form.copyWith(deliverTo: () => target)),
    );
    return FcMenu(
      actions: [
        choice(null),
        for (final target in targets) choice(target, section: 1),
        FcAction(
          label: words.routinesElsewhere,
          section: 2,
          onSelected: () async {
            final written = await showFcPrompt(
              context,
              title: words.routinesElsewhereTitle,
              message: words.routinesElsewhereText(machine.nameWithin(context)),
              confirm: words.routinesElsewhereUse,
            );
            if (written != null && written.trim().isNotEmpty && mounted) {
              widget.onChanged(_form.copyWith(deliverTo: written.trim));
            }
          },
        ),
      ],
      builder: (context, open) => FcRow(
        icon: FcIcon.send,
        title: words.routinesDeliver,
        value: words.delivery(_form.deliverTo),
        trailing: FcIconView(
          FcIcon.unfold,
          color: context.colors.textSecondary,
        ),
        disclosure: false,
        onTap: open,
      ),
    );
  }
}
