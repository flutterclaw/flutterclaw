import '../../../app/look/tool_names.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';

/// Tools of a set that people know under one name, such as "Read web pages".
final class RuleChoice {
  const RuleChoice(this.name, this.tools);

  final String name;
  final List<ToolDescriptor> tools;

  /// The rule each of these tools has of its own. Null without one, or when they
  /// differ, which only the advanced settings can bring about.
  RuleEffect? ownRule(Map<String, Object?> rules) =>
      hasOneRule(rules) && rules.containsKey(tools.first.name)
      ? RuleEffect.of(rules[tools.first.name])
      : null;

  bool hasOneRule(Map<String, Object?> rules) =>
      {
        for (final tool in tools)
          rules.containsKey(tool.name) ? RuleEffect.of(rules[tool.name]) : null,
      }.length ==
      1;
}

/// What can be decided one by one in the set of tools [set]. Empty when it is
/// about one thing only.
///
/// A tool that is called like its set is left out: a rule with that name counts
/// for the whole set.
List<RuleChoice> choicesIn(String set, AgentTools tools, Words words) {
  final byName = <String, List<ToolDescriptor>>{};
  for (final ToolView(:descriptor) in tools.tools) {
    if (descriptor.toolset != set) continue;
    byName
        .putIfAbsent(words.nameOfTool(descriptor.name), () => [])
        .add(descriptor);
  }
  if (byName.length < 2) return const [];
  return [
    for (final MapEntry(key: name, value: tools) in byName.entries)
      if (tools.every((tool) => tool.name != set)) RuleChoice(name, tools),
  ];
}

/// What all [rules] together say about [tools]. Null when they say nothing;
/// [differs] when they do not say the same about all of them.
({RuleEffect? effect, bool differs}) decidedOn(
  Iterable<ToolDescriptor> tools,
  ToolRules rules,
) {
  final effects = {for (final tool in tools) rules.effectOn(tool)};
  return (
    effect: effects.length == 1 ? effects.single : null,
    differs: effects.length > 1,
  );
}

/// The changes that give [choice] its own rule.
///
/// The strictest rule counts, so one for the whole [set] would overrule a looser
/// one. It is then written to each of the other tools instead.
Map<String, String?> changesFor(
  RuleChoice choice,
  RuleEffect? effect, {
  required String set,
  required AgentTools tools,
  required Map<String, Object?> rules,
}) {
  final whole = rules.containsKey(set) ? RuleEffect.of(rules[set]) : null;
  final all = [
    for (final tool in tools.tools)
      if (tool.descriptor.toolset == set) tool.descriptor.name,
  ];
  final mustSplit =
      whole != null &&
      effect != null &&
      effect.index < whole.index &&
      !all.contains(set);
  return {
    if (mustSplit) ...{
      set: null,
      for (final name in all)
        if (!rules.containsKey(name) ||
            RuleEffect.of(rules[name]).index < whole.index)
          name: whole.name,
    },
    for (final tool in choice.tools) tool.name: effect?.name,
  };
}

/// The changes that give the whole [set] one rule in the place of every other
/// one for its tools.
Map<String, String?> changesForAll(
  String set,
  RuleEffect? effect, {
  required AgentTools tools,
  required Map<String, Object?> rules,
}) => {
  for (final tool in tools.tools)
    if (tool.descriptor.toolset == set &&
        rules.containsKey(tool.descriptor.name))
      tool.descriptor.name: null,
  set: effect?.name,
};
