import '../migration/legacy_tools.dart';

/// What the tool [old] of version 1 is called now, in words for the model, such
/// as "camera with action=take". Tasks, skills and memory of that time still name
/// it. [known] are the tools there are. Null when there is no other name.
String? newNameOf(String old, Iterable<String> known) {
  final calls = <String, Set<String>>{};
  if (known.contains(old)) return null;
  for (final rule in successorsOf(old)) {
    final match = _rule.firstMatch(rule);
    if (match == null) continue;
    final name = RegExp('^${match[1]!.replaceAll('*', '.*')}\$');
    final condition = match[2];
    for (final tool in known.where(name.hasMatch)) {
      final conditions = calls[tool] ??= {};
      // A pattern is for rules and says nothing to a model.
      if (condition != null && !condition.contains('*')) {
        conditions.add(condition);
      }
    }
  }
  if (calls.isEmpty) return null;
  return [
    for (final MapEntry(key: tool, value: conditions) in calls.entries)
      conditions.isEmpty ? tool : '$tool with ${conditions.join(' or ')}',
  ].join(', ');
}

/// The names of version 1 in [text] and what they are now, for a run whose task
/// was written then. One that is an ordinary word as well does not count.
Map<String, String> oldNamesIn(
  String text,
  Iterable<String> Function() readKnown,
) {
  late final known = readKnown().toList();
  return {
    for (final name in {for (final match in _name.allMatches(text)) match[0]!})
      if (successorsOf(name).isNotEmpty) name: ?newNameOf(name, known),
  };
}

final RegExp _rule = RegExp(r'^([\w*-]+)(?:\((.*)\))?$');
final RegExp _name = RegExp(r'\b[a-z]+(?:_[a-z]+)+\b');
