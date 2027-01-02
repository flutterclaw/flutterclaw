import 'package:fc_core/fc_core.dart';

import 'arguments.dart';

/// What belongs to an entry of `tool_call` itself, in the spellings that models
/// use, and never counts as an argument of the tool.
const Set<String> _ownFields = {
  'name',
  'arguments',
  'calls',
  'id',
  'type',
  'index',
  'function',
  ..._otherNames,
};

const List<String> _otherNames = ['parameters', 'args', 'input'];

/// The arguments in [entry], one of the `calls` of `tool_call`. Small models
/// put them beside the name and leave `arguments` out or empty; those beside
/// filled ones are never mixed with them. Of those beside the name only the ones
/// that the tool [takes] count; without it all do.
CheckedArguments argumentsOfEntry(
  JsonMap entry, {
  bool Function(String name)? takes,
}) {
  final given = switch (entry['arguments']) {
    null => (arguments: const <String, Object?>{}, problem: null),
    final String text => decodeArguments(text),
    final other => switch (asJsonMap(other)) {
      final map? => (arguments: map, problem: null),
      null => (
        arguments: null,
        problem: 'The arguments must be a JSON object.',
      ),
    },
  };
  if (given.arguments == null || given.arguments!.isNotEmpty) return given;
  for (final name in _otherNames) {
    // A tool can have an argument of this name, so this is not clear.
    if (!_isNothing(entry[name])) {
      return (arguments: null, problem: 'Put "$name" into "arguments".');
    }
  }
  return (
    arguments: {
      for (final MapEntry(:key, :value) in entry.entries)
        if (!_ownFields.contains(key) && (takes?.call(key) ?? true)) key: value,
    },
    problem: null,
  );
}

bool _isNothing(Object? value) => switch (value) {
  null => true,
  final String text => text.trim().isEmpty,
  final Map<Object?, Object?> map => map.isEmpty,
  final List<Object?> list => list.isEmpty,
  _ => false,
};
