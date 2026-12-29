import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/look/deeds.dart';
import '../../../app/look/tool_rules.dart';
import '../../../app/look/toolsets.dart';
import '../../../app/parts/attempt.dart';
import '../../../app/services/app_services.dart';
import '../../../app/state/live_watch.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';
import 'rule_choice_row.dart';
import 'rule_choices.dart';

/// The rules for a set of tools as a whole and for each thing it can do.
class RulesOfSet extends ConsumerStatefulWidget {
  const RulesOfSet(this.toolset, {required this.tools, super.key});

  final String toolset;
  final AgentTools tools;

  @override
  ConsumerState<RulesOfSet> createState() => _RulesOfSetState();
}

class _RulesOfSetState extends ConsumerState<RulesOfSet> with Acting {
  /// What is being changed. Null stands for the whole set.
  RuleChoice? _changing;

  Future<void> _change(RuleChoice? choice, RuleEffect? effect) async {
    if (isBusy()) return;
    final RulesOfSet(:toolset, :tools) = widget;
    if (effect == RuleEffect.allow) {
      final words = context.words;
      final isSure = await (choice == null
          ? confirmAllowed(
              context,
              words.toolset(toolset),
              about: words.aboutToolset(toolset),
            )
          : confirmAllowed(context, choice.name));
      if (!isSure || !mounted) return;
    }
    _changing = choice;
    final settings = ref.read(thisPhoneProvider).settings;
    await act(
      () => settings.changeToolRules(
        choice == null
            ? changesForAll(
                toolset,
                effect,
                tools: tools,
                rules: settings.toolRules,
              )
            : changesFor(
                choice,
                effect,
                set: toolset,
                tools: tools,
                rules: settings.toolRules,
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final RulesOfSet(:toolset, :tools) = widget;
    final settings = ref.watch(thisPhoneProvider).settings;
    settings.all.watch(context);
    final rules = settings.toolRules;
    final read = settings.toolRulesRead;
    final choices = choicesIn(toolset, tools, words);
    final whole = decidedOn([
      for (final tool in tools.tools)
        if (tool.descriptor.toolset == toolset) tool.descriptor,
    ], read);
    return ListView(
      shrinkWrap: true,
      children: [
        FcSection(
          footer: words.agentsRulesWholeMore,
          children: [
            RuleChoiceRow(
              icon: iconOfToolset(toolset),
              title: words.agentsRulesWhole,
              about: words.aboutToolset(toolset),
              effect: rules.containsKey(toolset)
                  ? RuleEffect.of(rules[toolset])
                  : null,
              decided: whole.effect,
              isBusy: isBusy() && _changing == null,
              onRule: (effect) => unawaited(_change(null, effect)),
            ),
          ],
        ),
        FcSection(
          children: [
            for (final choice in choices)
              RuleChoiceRow(
                key: ValueKey(choice.name),
                icon: DeedOfTool(choice.tools.first.name, const {}).icon,
                title: choice.name,
                effect: choice.ownRule(rules),
                decided: decidedOn(choice.tools, read).effect,
                isBusy: isBusy() && _changing?.name == choice.name,
                onRule: (effect) => unawaited(_change(choice, effect)),
              ),
          ],
        ),
        SizedBox(height: MediaQuery.paddingOf(context).bottom),
      ],
    );
  }
}
