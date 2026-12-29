import 'package:fc_core/fc_core.dart' show asJsonMap;

import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'tool_names.dart';

const String _path = 'approvals.tools';

/// The rules about tools that hold for every agent of this phone.
extension RulesOfPhone on PhoneSettings {
  /// What each says, by the tool or the pattern it is about.
  Map<String, Object?> get toolRules => switch (this[_path]) {
    null => const {},
    // The agents read a mistake in a rule as the strictest one.
    final setting => asJsonMap(setting) ?? const {'*': 'deny'},
  };

  /// What they come to for a tool, decided by the code the agents use.
  ToolRules get toolRulesRead => ToolRules.parse(this[_path]);

  Future<void> removeToolRule(String about) =>
      set(_path, {...toolRules}..remove(about));

  /// Makes rules for tools or sets of tools. Null takes one back.
  Future<void> changeToolRules(Map<String, String?> effects) => set(_path, {
    for (final MapEntry(:key, :value) in toolRules.entries)
      if (!effects.containsKey(key)) key: value,
    for (final MapEntry(:key, :value) in effects.entries) key: ?value,
  });

  /// A rule that was made in the meantime stays.
  Future<void> putBackToolRule(String about, Object? effect) async {
    final rules = toolRules;
    if (rules.containsKey(about)) return;
    await set(_path, {...rules, about: effect});
  }
}

extension ToolRuleWords on Words {
  /// What a rule is about: "Files", "Calendar", "Search the web". A pattern is
  /// shown the way it was written, except for those that people can be told. One that
  /// makes no sense forbids everything.
  String aboutToolRule(String about) {
    if (about == '*' || !_isUnderstood(about)) return agentsAbilitiesAll;
    if (about == 'mcp-*') return agentsToolsServices;
    if (_part.firstMatch(about) case final part?) {
      final word = part[2] ?? part[3] ?? part[4]!;
      return agentsRulePart(nameOfTool(part[1]!), word.replaceAll('_', ' '));
    }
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
    return nameOfTool(tool);
  }

  /// What the rule [about] something does when [effect] was written next to it.
  String toolRuleEffect(String about, Object? effect) => _isUnderstood(about)
      ? switch (ToolRules.read(about, effect).effect) {
          RuleEffect.allow => agentsRuleAllows,
          RuleEffect.ask => agentsRuleAsks,
          RuleEffect.deny => agentsRuleForbids,
        }
      : agentsRuleUnreadable(revealed(about));

  static bool _isUnderstood(String about) =>
      ToolRules.read(about, null).about != null;

  /// The same as a choice, in one word.
  String ruleChoice(RuleEffect? effect) => switch (effect) {
    null => agentsRuleUsual,
    RuleEffect.allow => agentsRuleAllow,
    RuleEffect.ask => agentsRuleAsk,
    RuleEffect.deny => agentsRuleNever,
  };

  /// One thing that a tool does, alone or among several: `camera(action=scan)`,
  /// `screen(steps=*"action":"type"*)`, `camera(video=true)`.
  static final RegExp _part = RegExp(
    r'^([\w-]+)\((?:(?:action|kind)=(\w+)'
    r'|(?:steps|operations)=\*"action":"(\w+)"\*|(\w+)=true)\)$',
  );

  /// `*camera*`, or the name of a tool.
  static final RegExp _name = RegExp(r'^\*(\w+)\*$|^([\w-]+)$');
}
