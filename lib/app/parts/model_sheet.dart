import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../words/words.dart';
import '../navigation/app_navigator.dart';
import '../state/live_watch.dart';

/// Lets the user choose one of the models of [machine], and how hard it thinks.
///
/// A tap on a model is passed to [onModel] and closes the sheet; a tap on an
/// effort is passed to [onEffort] and does not.
Future<void> showModelSheet(
  BuildContext context, {
  required Machine machine,
  required String? modelId,
  required ValueChanged<ModelOption> onModel,
  String? agentId,
  String? effort,
  ValueChanged<String>? onEffort,
  VoidCallback? onUsual,
}) {
  unawaited(machine.models.refresh(agentId: agentId));
  return showFcSheet(
    context,
    title: context.words.pickModel,
    initial: 0.6,
    builder: (context) => _ModelSheet(
      machine: machine,
      modelId: modelId,
      onModel: onModel,
      effort: effort,
      onEffort: onEffort,
      onUsual: onUsual,
    ),
  );
}

class _ModelSheet extends StatefulWidget {
  const _ModelSheet({
    required this.machine,
    required this.modelId,
    required this.onModel,
    required this.effort,
    required this.onEffort,
    required this.onUsual,
  });

  final Machine machine;

  /// Null for the usual one.
  final String? modelId;
  final ValueChanged<ModelOption> onModel;
  final String? effort;

  /// Null where it cannot be chosen.
  final ValueChanged<String>? onEffort;

  /// Goes back to the model of the agent. Null where there is no such thing.
  final VoidCallback? onUsual;

  @override
  State<_ModelSheet> createState() => _ModelSheetState();
}

class _ModelSheetState extends State<_ModelSheet> {
  final _query = TextEditingController();
  late String? _effort = widget.effort;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  bool _fits(ModelOption model) {
    final text = '${model.name} ${model.id} ${model.providerName ?? ''}'
        .toLowerCase();
    return _query.text.toLowerCase().split(' ').every(text.contains);
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final menu = widget.machine.models.menu.watch(context);
    if (menu.options.isEmpty) {
      return SingleChildScrollView(
        child: FcEmpty(
          icon: FcIcon.model,
          title: words.pickModelEmpty,
          action: widget.machine.kind == MachineKind.phone
              ? words.pickModelAccounts
              : null,
          onAction: () {
            Navigator.pop(context);
            context.cover(const AddAccountCover());
          },
        ),
      );
    }
    final chosen = menu.options
        .where((model) => model.id == (widget.modelId ?? menu.defaultId))
        .firstOrNull;
    final found = menu.options.where(_fits).toList();
    final providers = <String, List<ModelOption>>{};
    for (final model in found) {
      (providers[model.providerName ?? model.provider] ??= []).add(model);
    }
    final efforts = chosen?.efforts ?? const <String>[];
    return CustomScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        if (menu.options.length > 8)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: FcSpace.x4),
              child: FcSearchField(
                hint: words.pickModelHint,
                controller: _query,
                onChanged: (_) => setState(() {}),
              ),
            ),
          ),
        if (widget.onEffort != null &&
            efforts.isNotEmpty &&
            _query.text.isEmpty)
          SliverToBoxAdapter(
            child: _Efforts(
              efforts: efforts,
              chosen: _effort,
              onChosen: (effort) {
                setState(() => _effort = effort);
                widget.onEffort!(effort);
              },
            ),
          ),
        if (widget.onUsual case final onUsual? when _query.text.isEmpty)
          SliverToBoxAdapter(
            child: FcSection(
              children: [
                FcCheckRow.single(
                  title: words.pickModelDefault,
                  selected: widget.modelId == null,
                  onTap: () {
                    onUsual();
                    Navigator.pop(context);
                  },
                ),
              ],
            ),
          ),
        if (found.isEmpty)
          SliverToBoxAdapter(
            child: FcEmpty(
              icon: FcIcon.search,
              title: words.pickModelNone(_query.text.trim()),
            ),
          ),
        for (final MapEntry(key: provider, value: models) in providers.entries)
          FcSliverSection(
            header: provider,
            itemCount: models.length,
            itemBuilder: (context, index) => _ModelRow(
              model: models[index],
              isChosen: widget.onUsual != null && widget.modelId == null
                  ? false
                  : models[index].id == chosen?.id,
              onTap: () {
                widget.onModel(models[index]);
                Navigator.pop(context);
              },
            ),
          ),
        const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
      ],
    );
  }
}

class _ModelRow extends StatelessWidget {
  const _ModelRow({
    required this.model,
    required this.isChosen,
    required this.onTap,
  });

  final ModelOption model;
  final bool isChosen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final facts = [
      if (model.contextWindow case final size?)
        words.pickModelContext(words.shortNumber(size)),
      if (model.seesImages == false) words.pickModelNoImages,
    ];
    return FcCheckRow.single(
      title: model.name,
      subtitle: model.warning ?? (facts.isEmpty ? null : facts.join(' · ')),
      subtitleTone: model.warning == null ? null : FcTone.needsYou,
      selected: isChosen,
      onTap: onTap,
    );
  }
}

/// Up to five are a segmented control, more are a list.
class _Efforts extends StatelessWidget {
  const _Efforts({
    required this.efforts,
    required this.chosen,
    required this.onChosen,
  });

  final List<String> efforts;
  final String? chosen;
  final ValueChanged<String> onChosen;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final value = efforts.contains(chosen)
        ? chosen!
        : efforts.contains('medium')
        ? 'medium'
        : efforts.first;
    if (efforts.length == 1 || efforts.length > 5) {
      return FcSection(
        header: words.pickEffort,
        children: [
          for (final effort in efforts)
            FcCheckRow.single(
              title: words.effort(effort),
              selected: effort == value,
              onTap: () => onChosen(effort),
            ),
        ],
      );
    }
    return FcSection(
      header: words.pickEffort,
      children: [
        FcRowSurface(
          child: FcChoice(
            label: words.pickEffort,
            options: {
              for (final effort in efforts) effort: words.effort(effort),
            },
            value: value,
            onChanged: onChosen,
          ),
        ),
      ],
    );
  }
}

extension EffortWords on Words {
  /// The machines agree on these names. One that is new is shown as it is.
  String effort(String name) => switch (name) {
    'none' || 'off' => pickEffortNone,
    'minimal' => pickEffortMinimal,
    'low' => pickEffortLow,
    'medium' => pickEffortMedium,
    'high' => pickEffortHigh,
    'xhigh' => pickEffortXhigh,
    'max' => pickEffortMax,
    _ => name,
  };
}
