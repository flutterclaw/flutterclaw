import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/look/tool_rules.dart';
import '../../../app/look/toolsets.dart';
import '../../../app/parts/attempt.dart';
import '../../../app/parts/loaded.dart';
import '../../../app/services/app_services.dart';
import '../../../app/services/linux_home.dart';
import '../../../app/state/live_watch.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';
import 'changes.dart';
import 'rule_choice_row.dart';
import 'rule_choices.dart';
import 'rule_row.dart';
import 'rules_of_set.dart';

/// Leads to the rules that hold for every agent of this phone, and says which there
/// are. [agentId] is one of them: all know the same sets of tools.
class RulesForAll extends ConsumerWidget {
  const RulesForAll({required this.agentId, super.key});

  final String agentId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final settings = ref.watch(thisPhoneProvider).settings;
    settings.all.watch(context);
    final rules = settings.toolRules;
    return FcSection(
      footer: words.agentsRulesFirst,
      children: [
        FcRow(
          title: words.agentsRulesAll,
          subtitle: rules.isEmpty
              ? words.agentsRulesAllNone
              : [
                  for (final MapEntry(key: about, value: effect)
                      in rules.entries)
                    words.appNamed(
                      words.aboutToolRule(about),
                      words.ruleChoice(ToolRules.read(about, effect).effect),
                    ),
                ].join('\n'),
          maxSubtitleLines: 6,
          onTap: () => showFcSheet<void>(
            context,
            title: words.agentsRulesAll,
            builder: (_) => _RulesSheet(agentId),
          ),
        ),
      ],
    );
  }
}

class _RulesSheet extends ConsumerStatefulWidget {
  const _RulesSheet(this.agentId);

  final String agentId;

  @override
  ConsumerState<_RulesSheet> createState() => _RulesSheetState();
}

class _RulesSheetState extends ConsumerState<_RulesSheet> with Acting {
  /// What is being changed. The rules are written together, so there is only one
  /// at a time.
  String? _changing;

  PhoneSettings get _settings => ref.read(thisPhoneProvider).settings;

  Future<void> _rule(String toolset, RuleEffect? effect) async {
    if (isBusy()) return;
    if (effect == RuleEffect.allow) {
      final words = context.words;
      final isSure = await confirmAllowed(
        context,
        words.toolset(toolset),
        about: words.aboutToolset(toolset),
      );
      if (!isSure || !mounted) return;
    }
    _changing = toolset;
    await act(() => _settings.changeToolRules({toolset: effect?.name}));
  }

  Future<void> _remove(String about) async {
    if (isBusy()) return;
    final words = context.words;
    final last = lastingContext(context);
    final settings = _settings;
    final effect = settings.toolRules[about];
    _changing = about;
    final isDone = await act(() => settings.removeToolRule(about));
    if (!isDone || !mounted) return;
    showFcNotice(
      context,
      words.agentsRuleGone,
      icon: FcIcon.delete,
      action: words.appUndo,
      // The sheet may be closed by then.
      onAction: () =>
          attempt(last, () => settings.putBackToolRule(about, effect)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final phone = ref.watch(thisPhoneProvider);
    phone.settings.all.watch(context);
    final services = phone.services.all.watch(context);
    final linux = ref.watch(linuxProvider).state.watch(context);
    final rules = phone.settings.toolRules;
    final read = phone.settings.toolRulesRead;
    return CustomScrollView(
      slivers: [
        Loaded<AgentTools>.sliver(
          load: () => phone.agents.tools(widget.agentId),
          about: services,
          waiting: const FcSkeleton.rows(8),
          builder: (context, tools, _) {
            final sets = [
              for (final Toolset(:id) in tools.sets)
                if (id != discoveryToolset &&
                    (id != 'terminal' || linux is! LinuxUnsupported))
                  id,
            ];
            final choices = {
              for (final id in sets) id: choicesIn(id, tools, words),
            };
            // These are shown with their set.
            final single = {
              for (final choice in choices.values.expand((it) => it))
                if (choice.hasOneRule(rules))
                  for (final tool in choice.tools) tool.name,
            };
            final others = [
              for (final about in rules.keys)
                if (!sets.contains(about) && !single.contains(about)) about,
            ];
            return FcSliverGroup(
              slivers: [
                // Before the long list, because some of them may be mistakes
                // that forbid everything.
                if (others.isNotEmpty)
                  FcSliverSection(
                    header: words.agentsRulesOther,
                    footer: words.agentsRulesOtherMore,
                    itemCount: others.length,
                    itemBuilder: (context, index) {
                      final about = others[index];
                      return RuleRow(
                        key: ValueKey(about),
                        title: words.aboutToolRule(about),
                        subtitle: words.toolRuleEffect(about, rules[about]),
                        button: words.appRemove,
                        isBusy: isBusy() && _changing == about,
                        onPressed: () => _remove(about),
                      );
                    },
                  ),
                FcSliverSection(
                  footer: words.agentsRulesAllMore,
                  itemCount: sets.length,
                  itemBuilder: (context, index) {
                    final id = sets[index];
                    final decided = decidedOn([
                      for (final tool in tools.tools)
                        if (tool.descriptor.toolset == id) tool.descriptor,
                    ], read);
                    if (choices[id]!.isNotEmpty) {
                      return FcRow(
                        key: ValueKey(id),
                        icon: iconOfToolset(id),
                        title: words.toolset(id),
                        subtitle: words.aboutToolset(id),
                        value: decided.differs
                            ? words.agentsRulesDiffer
                            : words.ruleChoice(decided.effect),
                        onTap: () => showFcSheet<void>(
                          context,
                          title: words.toolset(id),
                          builder: (_) => RulesOfSet(id, tools: tools),
                        ),
                      );
                    }
                    return RuleChoiceRow(
                      key: ValueKey(id),
                      icon: iconOfToolset(id),
                      title: words.toolset(id),
                      about: words.aboutToolset(id),
                      effect: rules.containsKey(id)
                          ? RuleEffect.of(rules[id])
                          : null,
                      decided: decided.effect,
                      isBusy: isBusy() && _changing == id,
                      onRule: (effect) => unawaited(_rule(id, effect)),
                    );
                  },
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}
