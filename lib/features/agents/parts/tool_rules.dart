import 'package:fc_core/fc_core.dart' show asJsonMap;
import 'package:fc_design/fc_design.dart';
import 'package:fc_phone/fc_phone.dart' show PhoneAbility;
import 'package:flutter/widgets.dart';

import '../../../app/look/abilities.dart';
import '../../../app/look/deeds.dart';
import '../../../app/look/toolsets.dart';
import '../../../app/parts/attempt.dart';
import '../../../app/services/app_services.dart';
import '../../../app/state/live_watch.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';
import 'changes.dart';
import 'rule_row.dart';
import 'toolsets_of_agent.dart';

const String _path = 'approvals.tools';

/// The rules about tools that hold for every agent of this phone.
extension ToolRules on PhoneSettings {
  /// What each says, by the tool or the pattern it is about.
  Map<String, Object?> get toolRules => switch (this[_path]) {
    null => const {},
    // The agents read a mistake in a rule as the strictest one.
    final setting => asJsonMap(setting) ?? const {'*': 'deny'},
  };

  Future<void> removeToolRule(String about) =>
      set(_path, {...toolRules}..remove(about));

  /// A rule that was made in the meantime stays.
  Future<void> putBackToolRule(String about, Object? effect) async {
    final rules = toolRules;
    if (rules.containsKey(about)) return;
    await set(_path, {...rules, about: effect});
  }
}

extension ToolRuleWords on Words {
  /// What a rule is about: "Calendar", "Searching the web". A pattern is shown the
  /// way it was written.
  String aboutToolRule(String about) {
    final name = _name.firstMatch(about);
    if (name == null) return revealed(about);
    final tool = switch (name[1] ?? name[2]!) {
      // A part of the name, in rules that were made of the settings of version 1.
      'reminder' => 'reminders',
      'contact' => 'contacts',
      'notification' => 'notifications',
      'shortcut' => 'run_shortcut',
      final tool => tool,
    };
    if (_abilityOf(tool) case final known?) return ability(known);
    return switch (tool) {
      'memory' => toolset('memory'),
      'send_message' => toolset('messaging'),
      'cronjob_manage' => toolset('automation'),
      _ when serviceOfToolset(tool) != null => toolset(tool),
      _ => doing(DeedOfTool(tool, const {})),
    };
  }

  /// What the rule says. What is not understood forbids, here and for the agents.
  String toolRuleEffect(Object? effect) =>
      switch (effect.toString().trim().toLowerCase()) {
        'allow' => agentsRuleAllows,
        'ask' => agentsRuleAsks,
        _ => agentsRuleForbids,
      };

  /// `*camera*`, or the name of a tool.
  static final RegExp _name = RegExp(r'^\*(\w+)\*$|^([\w-]+)$');

  /// The part of the phone that is all a tool is about.
  static PhoneAbility? _abilityOf(String tool) => switch (tool) {
    'clipboard' => PhoneAbility.clipboard,
    'compose' => PhoneAbility.messages,
    'media' => PhoneAbility.media,
    'open' => PhoneAbility.apps,
    'phone_status' => PhoneAbility.status,
    _ => abilityOfTool(tool),
  };
}

/// The rules for all agents, each with a button that removes it. Nothing without
/// rules.
class RulesForAll extends ConsumerStatefulWidget {
  const RulesForAll({super.key});

  @override
  ConsumerState<RulesForAll> createState() => _RulesForAllState();
}

class _RulesForAllState extends ConsumerState<RulesForAll> with Acting {
  /// The one that is being removed. They are written together, so there is only
  /// one at a time.
  String? _leaving;

  Future<void> _remove(String about) async {
    if (isBusy()) return;
    final words = context.words;
    final last = lastingContext(context);
    final settings = ref.read(thisPhoneProvider).settings;
    final effect = settings.toolRules[about];
    _leaving = about;
    final isDone = await act(() => settings.removeToolRule(about));
    if (!isDone || !mounted) return;
    showFcNotice(
      context,
      words.agentsRuleGone,
      icon: FcIcon.delete,
      action: words.appUndo,
      // The page may be closed by then.
      onAction: () =>
          attempt(last, () => settings.putBackToolRule(about, effect)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final settings = ref.watch(thisPhoneProvider).settings;
    settings.all.watch(context);
    final rules = [...settings.toolRules.entries];
    if (rules.isEmpty) return const SliverToBoxAdapter();
    return FcSliverSection(
      header: words.agentsRulesAll,
      footer: words.agentsRulesAllMore,
      itemCount: rules.length,
      itemBuilder: (context, index) {
        final MapEntry(key: about, value: effect) = rules[index];
        return RuleRow(
          key: ValueKey(about),
          title: words.aboutToolRule(about),
          subtitle: words.toolRuleEffect(effect),
          button: words.appRemove,
          isBusy: isBusy() && _leaving == about,
          onPressed: () => _remove(about),
        );
      },
    );
  }
}
