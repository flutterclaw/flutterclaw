import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import 'json_limits.dart';
import 'json_repair.dart';

/// The arguments of a call after checking them, or what is wrong with them.
typedef CheckedArguments = ({JsonMap? arguments, String? problem});

/// Reads the text a model wrote as arguments. Blank text is an empty object, and
/// one with small mistakes is read as it was meant.
CheckedArguments decodeArguments(String text) {
  if (text.trim().isEmpty) return (arguments: {}, problem: null);
  final read = _decode(text);
  if (read.arguments != null) return read;
  final repaired = repairedJsonObject(text);
  return repaired == null ? read : _decode(repaired);
}

CheckedArguments _decode(String text) {
  try {
    final decoded = jsonDecode(text);
    final problem = jsonProblem(decoded);
    if (problem != null) {
      return (
        arguments: null,
        problem: 'The arguments cannot be used: $problem.',
      );
    }
    final map = asJsonMap(decoded);
    if (map != null) return (arguments: map, problem: null);
    if (decoded == null) return (arguments: {}, problem: null);
    return (arguments: null, problem: 'The arguments must be a JSON object.');
  } on FormatException catch (error) {
    return (
      arguments: null,
      problem: 'The arguments are not valid JSON: ${error.message}.',
    );
  }
}

/// Checks [arguments] against the top level of [schema] and repairs what models
/// commonly get wrong without changing the meaning: numbers and booleans
/// written as text, one value where a list is expected, a nested object sent as
/// a string, and `null` for an optional argument.
CheckedArguments checkArguments(JsonMap arguments, JsonMap schema) {
  final properties = schema.object('properties') ?? const {};
  final required = schema.strings('required').toSet();
  final checked = <String, Object?>{};
  final problems = <String>[];
  arguments.forEach((name, value) {
    final property = asJsonMap(properties[name]);
    if (value == null) {
      if (_accepts(property, 'null')) checked[name] = null;
      return;
    }
    if (property == null) {
      checked[name] = value;
      return;
    }
    final repaired = _repair(value, property);
    if (repaired == null) {
      problems.add('"$name" must be ${_nameOf(property)}');
      return;
    }
    final choices = property.list('enum');
    if (choices.isNotEmpty && !choices.contains(repaired)) {
      problems.add('"$name" must be one of ${choices.join(', ')}');
      return;
    }
    checked[name] = repaired;
  });
  for (final name in required) {
    if (!checked.containsKey(name) &&
        !problems.any((problem) => problem.startsWith('"$name"'))) {
      problems.add('"$name" is missing');
    }
  }
  if (problems.isEmpty) return (arguments: checked, problem: null);
  final expected = [
    for (final name in properties.keys)
      required.contains(name) ? name : '$name (optional)',
  ].join(', ');
  return (
    arguments: null,
    problem: '${problems.join('; ')}. Expected arguments: $expected.',
  );
}

Set<String> _typesOf(JsonMap property) => switch (property['type']) {
  final String type => {type},
  final List<Object?> types => types.whereType<String>().toSet(),
  _ => const {},
};

bool _accepts(JsonMap? property, String type) =>
    property != null && _typesOf(property).contains(type);

/// The value in a type the schema accepts, or null when there is none.
Object? _repair(Object value, JsonMap property) {
  final types = _typesOf(property);
  // Without a plain type (`anyOf`, `$ref`) the tool has to judge itself.
  if (types.isEmpty || types.any((type) => _isOf(value, type))) {
    return value is double &&
            !types.contains('number') &&
            types.contains('integer')
        ? value.toInt()
        : value;
  }
  for (final type in types) {
    final repaired = switch ((type, value)) {
      ('integer', final String text) => int.tryParse(text.trim()),
      ('number', final String text) => _numberFrom(text),
      ('boolean', final String text) => switch (text.trim().toLowerCase()) {
        'true' => true,
        'false' => false,
        _ => null,
      },
      ('string', final num number) => '$number',
      ('string', final bool flag) => '$flag',
      ('object', final String text) => _objectFrom(text),
      ('array', final String text) => _listFrom(text, property),
      ('array', final Map<Object?, Object?> map) => [map],
      ('array', final num number) => [number],
      _ => null,
    };
    if (repaired != null) return repaired;
  }
  return null;
}

num? _numberFrom(String text) {
  final number = num.tryParse(text.trim());
  return number != null && number.isFinite ? number : null;
}

List<Object?>? _listFrom(String text, JsonMap property) {
  if (text.trimLeft().startsWith('[')) {
    try {
      final decoded = jsonDecode(text);
      if (decoded is List<Object?>) {
        return jsonProblem(decoded) == null ? decoded : null;
      }
    } on FormatException {
      // An ordinary text that happens to start with a bracket.
    }
  }
  final items = property.object('items');
  final wantsText = items == null || _accepts(items, 'string');
  if (wantsText) return [text];
  final object = _objectFrom(text);
  return object == null ? null : [object];
}

JsonMap? _objectFrom(String text) {
  final object = tryDecodeJsonObject(text);
  return jsonProblem(object) == null ? object : null;
}

bool _isOf(Object value, String type) => switch (type) {
  'string' => value is String,
  'integer' =>
    value is int || (value is double && value == value.truncateToDouble()),
  'number' => value is num,
  'boolean' => value is bool,
  'array' => value is List,
  'object' => value is Map,
  _ => false,
};

String _nameOf(JsonMap property) => _typesOf(property)
    .map(
      (type) => switch (type) {
        'integer' || 'array' || 'object' => 'an $type',
        _ => 'a $type',
      },
    )
    .join(' or ');
