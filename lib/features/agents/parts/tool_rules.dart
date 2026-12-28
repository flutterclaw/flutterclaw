import 'package:fc_core/fc_core.dart' show asJsonMap;
import 'package:fc_phone/fc_phone.dart' show PhoneAbility;

import '../../../app/look/abilities.dart';
import '../../../app/look/deeds.dart';
import '../../../app/look/toolsets.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';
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

  /// Makes the only rule about a set of tools. Null takes it back.
  Future<void> setToolRule(String toolset, String? effect) => set(_path, {
    ...{...toolRules}..remove(toolset),
    toolset: ?effect,
  });

  /// A rule that was made in the meantime stays.
  Future<void> putBackToolRule(String about, Object? effect) async {
    final rules = toolRules;
    if (rules.containsKey(about)) return;
    await set(_path, {...rules, about: effect});
  }
}

/// What a rule can say, by its name in the settings.
enum ToolRuling {
  allow,
  ask,
  deny;

  /// What is not understood forbids, here and for the agents.
  factory ToolRuling.of(Object? setting) =>
      values.asNameMap()['$setting'.trim().toLowerCase()] ?? deny;
}

extension ToolRuleWords on Words {
  /// What a rule is about: "Files", "Calendar", "Searching the web". A pattern is
  /// shown the way it was written.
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
      'send_message' => toolset('messaging'),
      'cronjob_manage' => toolset('automation'),
      _ when aboutToolset(tool) != null => toolset(tool),
      _ => doing(DeedOfTool(tool, const {})),
    };
  }

  /// What the rule says.
  String toolRuleEffect(Object? effect) => switch (ToolRuling.of(effect)) {
    ToolRuling.allow => agentsRuleAllows,
    ToolRuling.ask => agentsRuleAsks,
    ToolRuling.deny => agentsRuleForbids,
  };

  /// The same as a choice, in one word.
  String toolRuling(ToolRuling? ruling) => switch (ruling) {
    null => agentsRuleUsual,
    ToolRuling.allow => agentsRuleAllow,
    ToolRuling.ask => agentsRuleAsk,
    ToolRuling.deny => agentsRuleNever,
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
