import 'dart:async';
import 'dart:math' as math;

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:fc_llm/fc_llm.dart' show nearestEffort;
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/advanced_fold.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/model_sheet.dart';
import '../../app/parts/stand_ins.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'parts/answer_settings.dart';
import 'parts/changes.dart';
import 'parts/efforts.dart';
import 'parts/fallback_row.dart';
import 'parts/known_agent.dart';
import 'parts/model_names.dart';

/// The model an agent uses.
class AgentModelPage extends StatelessWidget {
  const AgentModelPage({
    required this.machineId,
    required this.agentId,
    super.key,
  });

  final String machineId;
  final String agentId;

  @override
  Widget build(BuildContext context) => OfAgent.own(
    machineId: machineId,
    agentId: agentId,
    builder: (context, own) => _ModelView(own),
  );
}

class _ModelView extends ConsumerStatefulWidget {
  const _ModelView(this.own);

  final OwnAgent own;

  @override
  ConsumerState<_ModelView> createState() => _ModelViewState();
}

class _ModelViewState extends ConsumerState<_ModelView> with Acting {
  static const double _fewestSteps = 10;
  static const double _mostSteps = 300;

  /// While the slider moves.
  double? _steps;

  AgentProfile get _profile => widget.own.profile;
  Machine get _machine => widget.own.agent.machine;

  @override
  void initState() {
    super.initState();
    _machine.models.refresh(agentId: _profile.id).ignore();
  }

  Future<bool> _change(
    Object key,
    AgentProfile Function(AgentProfile agent) edit,
  ) => act(() => widget.own.home.change(_profile.id, edit), key: key);

  void _chooseModel() => unawaited(
    showModelSheet(
      context,
      machine: _machine,
      modelId: _profile.model?.toString(),
      provider: _profile.model?.provider,
      agentId: _profile.id,
      onModel: (option) {
        final model = ModelRef.tryParse(option.id);
        if (model == null) return;
        _change('model', (agent) {
          final efforts = effortsOf(option);
          return agent.copyWith(
            model: model,
            // Another model may not know how to think that hard.
            effort: efforts.contains(agent.effort) ? agent.effort : null,
            fallbacks: fallbacksWithout(agent.fallbacks, model),
          );
        });
      },
    ),
  );

  void _addFallback() => unawaited(
    showModelSheet(
      context,
      machine: _machine,
      modelId: '',
      agentId: _profile.id,
      onModel: (option) {
        final model = ModelRef.tryParse(option.id);
        if (model == null) return;
        final accounts = ref.read(thisPhoneProvider).accounts;
        if (model == (_profile.model ?? accounts.models.value.model)) {
          return showFcNotice(context, context.words.agentsFallbackSame);
        }
        _change(
          'fallbacks',
          (agent) => agent.copyWith(
            fallbacks: [
              for (final other in agent.fallbacks ?? const <ModelRef>[])
                if (other != model) other,
              model,
            ],
          ),
        );
      },
    ),
  );

  /// Null for what applies to all agents, empty for nobody.
  void _decide(List<ModelRef>? fallbacks) => unawaited(
    _change('fallbacks', (agent) => agent.copyWith(fallbacks: fallbacks)),
  );

  void _moveFallback(ModelRef model, int by) => unawaited(
    _change('fallbacks', (agent) {
      final all = [...?agent.fallbacks];
      final from = all.indexOf(model);
      if (from < 0) return agent;
      all
        ..removeAt(from)
        ..insert((from + by).clamp(0, all.length), model);
      return agent.copyWith(fallbacks: all);
    }),
  );

  Future<void> _removeFallback(ModelRef model) async {
    final index = _profile.fallbacks?.indexOf(model) ?? 0;
    final last = lastingContext(context);
    final OwnAgent(:home, :profile) = widget.own;
    final words = context.words;
    final isDone = await _change(
      'fallbacks',
      (agent) =>
          agent.copyWith(fallbacks: fallbacksWithout(agent.fallbacks, model)),
    );
    if (!isDone || !mounted) return;
    showFcNotice(
      context,
      words.agentsFallbackRemoved,
      action: words.appUndo,
      // The page may be closed by then.
      onAction: () => attempt(
        last,
        () => home.change(profile.id, (agent) {
          final all = [...?agent.fallbacks];
          if (all.contains(model)) return agent;
          return agent.copyWith(
            fallbacks: all..insert(math.min(index, all.length), model),
          );
        }),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final menu = _machine.models.menu.watch(context);
    if (menu.options.isEmpty) {
      return FcPage(
        title: words.agentsModel,
        grouped: true,
        slivers: [
          SliverFillRemaining(
            hasScrollBody: false,
            child: FcEmpty(
              icon: FcIcon.model,
              title: words.pickModelEmpty,
              text: words.agentsModelNoAccount(_profile.name),
              action: words.pickModelAccounts,
              onAction: () => context.cover(const AddAccountCover()),
            ),
          ),
        ],
      );
    }
    final own = _profile.model?.toString();
    final shared = usualModel(context, ref)?.toString();
    final used = menu.find(
      own ?? shared,
      provider: (_profile.model ?? usualModel(context, ref))?.provider,
    );
    final usual = shared == null ? null : modelName(context, _machine, shared);
    final efforts = effortsOf(used);
    // Another model may have been chosen for all agents since.
    final effort = switch (_profile.effort) {
      final wanted? => nearestEffort(wanted, efforts),
      null => null,
    };
    final fallbacks = _profile.fallbacks ?? const <ModelRef>[];
    final forAll = ref
        .watch(thisPhoneProvider)
        .accounts
        .models
        .watch(context)
        .fallbacks;
    // Its account is not connected any more.
    final gone = fallbacks
        .where(
          (model) =>
              menu.options.every((option) => option.provider != model.provider),
        )
        .firstOrNull;
    final steps = _steps ?? _profile.maxTurns.toDouble();
    return FcPage(
      title: words.agentsModel,
      grouped: true,
      slivers: [
        SliverList.list(
          children: [
            FcSection(
              footer: words.agentsModelMore,
              children: [
                FcCheckRow.single(
                  title: words.agentsModelShared,
                  subtitle: usual,
                  selected: own == null,
                  onTap: () =>
                      _change('model', (agent) => agent.copyWith(model: null)),
                ),
                FcCheckRow.single(
                  title: words.agentsModelOwn,
                  subtitle: own == null
                      ? words.agentsModelOwnMore
                      : modelName(context, _machine, own),
                  selected: own != null,
                  onTap: _chooseModel,
                ),
              ],
            ),
            if (efforts.isNotEmpty)
              FcSection(
                children: [
                  AgentEffortRow(
                    efforts: efforts,
                    chosen: effort,
                    onChosen: (effort) => _change(
                      'effort',
                      (agent) => agent.copyWith(effort: effort),
                    ),
                  ),
                ],
              ),
            AdvancedFold(
              about: words.agentsModelAdvanced,
              problem: gone == null
                  ? null
                  : words.agentsFallbackGone(
                      modelName(context, _machine, '$gone')!,
                    ),
              children: [
                StandInSection(
                  header: words.agentsFallbacks,
                  models: _profile.fallbacks,
                  autoLabel: forAll == null
                      ? null
                      : words.agentsFallbacksShared,
                  autoText: switch (forAll) {
                    null => null,
                    [] => words.agentsFallbacksSharedNever,
                    final models => words.list([
                      for (final model in models)
                        modelName(context, _machine, '$model')!,
                    ]),
                  },
                  addLabel: words.agentsFallbackAdd,
                  busy: isBusy('fallbacks'),
                  onAuto: () => _decide(null),
                  onNever: () => _decide(const []),
                  onAdd: _addFallback,
                  rows: [
                    for (final (index, model) in fallbacks.indexed)
                      FallbackRow(
                        key: ValueKey(model),
                        position: index + 1,
                        name: modelName(context, _machine, '$model')!,
                        onUp: index == 0
                            ? null
                            : () => _moveFallback(model, -1),
                        onDown: index == fallbacks.length - 1
                            ? null
                            : () => _moveFallback(model, 1),
                        onRemove: () => _removeFallback(model),
                      ),
                  ],
                ),
                FcSection(
                  header: words.agentsSteps,
                  footer: words.agentsStepsMore,
                  children: [
                    FcRowSurface(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          WholeWords(
                            words.agentsStepsCount(steps.round()),
                            style: context.type.body,
                          ),
                          FcSlider(
                            label: words.agentsSteps,
                            value: steps.clamp(_fewestSteps, _mostSteps),
                            min: _fewestSteps,
                            max: _mostSteps,
                            divisions: (_mostSteps - _fewestSteps) ~/ 10,
                            format: (value) =>
                                words.agentsStepsCount(value.round()),
                            onChanged: (value) =>
                                setState(() => _steps = value),
                            onChangeEnd: (value) async {
                              await _change(
                                'steps',
                                (agent) =>
                                    agent.copyWith(maxTurns: value.round()),
                              );
                              if (mounted) setState(() => _steps = null);
                            },
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                AnswerSettings(profile: _profile, onChange: _change),
              ],
            ),
          ],
        ),
      ],
    );
  }
}
