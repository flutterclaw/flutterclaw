import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/look/tool_rules.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';

/// Whether every agent may do [what] without asking. [about] tells more, because
/// a name alone does not say all that would be allowed.
Future<bool> confirmAllowed(
  BuildContext context,
  String what, {
  String? about,
}) {
  final words = context.words;
  return showFcConfirm(
    context,
    title: words.agentsRuleAllowTitle(what),
    message: [?about, words.agentsRuleAllowWarning].join('\n\n'),
    confirm: words.agentsRuleAllow,
    destructive: true,
  );
}

/// Tools, what is decided about them, and the choice.
class RuleChoiceRow extends StatelessWidget {
  const RuleChoiceRow({
    required this.icon,
    required this.title,
    required this.effect,
    required this.decided,
    required this.isBusy,
    required this.onRule,
    this.about,
    super.key,
  });

  final FcIcon icon;
  final String title;
  final String? about;

  /// Null without a rule.
  final RuleEffect? effect;

  /// What counts for all of them, which can come from another rule.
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
        icon: icon,
        title: title,
        subtitle: _lines([
          ?about,
          if (decided case final decided? when decided != effect)
            effect == null
                ? words.agentsRuleElsewhere(words.ruleChoice(decided))
                : words.agentsRuleStricter(words.ruleChoice(decided)),
        ]),
        value: words.ruleChoice(effect),
        busy: isBusy,
        trailing: const FcRowArrow.choice(),
        disclosure: false,
        onTap: open,
      ),
    );
  }

  static String? _lines(List<String> lines) =>
      lines.isEmpty ? null : lines.join('\n');
}
