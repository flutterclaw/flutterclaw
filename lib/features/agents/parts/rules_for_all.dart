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
import 'large_text.dart';
import 'rule_row.dart';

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
          maxSubtitleLines: linesFor(context, 6),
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
      final isSure = await showFcConfirm(
        context,
        title: words.agentsRuleAllowTitle(words.toolset(toolset)),
        // The name alone does not tell all that would be allowed.
        message: [
          ?words.aboutToolset(toolset),
          words.agentsRuleAllowWarning,
        ].join('\n\n'),
        confirm: words.agentsRuleAllow,
        destructive: true,
      );
      if (!isSure || !mounted) return;
    }
    _changing = toolset;
    await act(() => _settings.setToolRule(toolset, effect?.name));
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

  /// What all rules together say about every tool of [toolset]. Null when they do
  /// not say the same about all of them, or nothing.
  static RuleEffect? _decided(
    ToolRules rules,
    AgentTools tools,
    String toolset,
  ) {
    final effects = {
      for (final tool in tools.tools)
        if (tool.descriptor.toolset == toolset) rules.effectOn(tool.descriptor),
    };
    return effects.length == 1 ? effects.single : null;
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
            final others = [
              for (final about in rules.keys)
                if (!sets.contains(about)) about,
            ];
            return SliverMainAxisGroup(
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
                    return _SetRow(
                      key: ValueKey(id),
                      toolset: id,
                      effect: rules.containsKey(id)
                          ? RuleEffect.of(rules[id])
                          : null,
                      decided: _decided(read, tools, id),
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

/// A set of tools and what is decided about it.
class _SetRow extends StatelessWidget {
  const _SetRow({
    required this.toolset,
    required this.effect,
    required this.decided,
    required this.isBusy,
    required this.onRule,
    super.key,
  });

  final String toolset;

  /// Null without a rule.
  final RuleEffect? effect;

  /// What counts for all of it, which can come from another rule.
  final RuleEffect? decided;
  final bool isBusy;
  final ValueChanged<RuleEffect?> onRule;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return FcMenu(
      actions: [
        for (final choice in [null, ...RuleEffect.values])
          FcAction(
            label: words.ruleChoice(choice),
            subtitle: switch (choice) {
              null => words.agentsRuleUsualMore,
              RuleEffect.ask => words.agentsRuleAsks,
              RuleEffect.allow => words.agentsRuleAllows,
              RuleEffect.deny => words.agentsRuleForbids,
            },
            selected: choice == effect,
            onSelected: () {
              if (choice != effect) onRule(choice);
            },
          ),
      ],
      builder: (context, open) => FcRow(
        icon: iconOfToolset(toolset),
        title: words.toolset(toolset),
        subtitle: [
          ?words.aboutToolset(toolset),
          if (decided case final decided? when decided != effect)
            effect == null
                ? words.agentsRuleElsewhere(words.ruleChoice(decided))
                : words.agentsRuleStricter(words.ruleChoice(decided)),
        ].join('\n'),
        value: words.ruleChoice(effect),
        busy: isBusy,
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
