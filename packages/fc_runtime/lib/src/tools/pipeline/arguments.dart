import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../text_window.dart';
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
/// a string, and `null` or a blank text for an optional argument that cannot be
/// that.
///
/// Where the tool takes `null`, it stays: for many services it means "remove
/// this", and a call without it would change nothing and say that it went well.
/// A blank text there could mean either, so it is a problem.
CheckedArguments checkArguments(JsonMap arguments, JsonMap schema) {
  final properties = schema.object('properties') ?? const {};
  final required = schema.strings('required').toSet();
  final checked = <String, Object?>{};
  final problems = <String>[];
  arguments.forEach((name, value) {
    final property = asJsonMap(properties[name]);
    if (value == null) {
      final allowsIt = property == null
          ? _allowsOthersToBeNull(schema, properties)
          : _allowsNull(property, schema);
      if (allowsIt) checked[name] = null;
      return;
    }
    if (property == null) {
      checked[name] = value;
      return;
    }
    if (!required.contains(name) &&
        value is String &&
        value.trim().isEmpty &&
        !_allowsText(value, property) &&
        !_allowsNull(property, schema)) {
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

/// Whether a tool with [schema] says that it has an argument called [name], or
/// that it takes others than those it names.
bool takesArgument(String name, JsonMap schema) {
  final properties = schema.object('properties');
  final others = schema['additionalProperties'];
  return properties == null ||
      properties.containsKey(name) ||
      others == true ||
      others is Map;
}

/// What to tell a model about names in [arguments] that one of our own tools
/// does not have and has ignored. Null when there are none.
String? unknownArguments(String tool, JsonMap arguments, JsonMap schema) {
  final unknown = [
    for (final name in arguments.keys)
      if (!takesArgument(name, schema)) _plainName(name),
  ];
  final known = schema.object('properties') ?? const {};
  // A tool without arguments does the same whatever it is given.
  if (unknown.isEmpty || known.isEmpty) return null;
  return '$tool ignored what it does not know: ${unknown.take(5).join(', ')}. '
      'Its arguments: ${known.keys.join(', ')}.';
}

String _plainName(String name) =>
    safeHead(name.replaceAll(RegExp('[^A-Za-z0-9_.-]+'), '_'), 40);

/// Whether [value], a blank text, is something [property] can be. Without a
/// plain type the tool has to judge itself.
bool _allowsText(String value, JsonMap property) {
  final choices = property.list('enum');
  if (choices.isNotEmpty) return choices.contains(value);
  final types = _typesOf(property);
  return types.isEmpty || types.contains('string');
}

Set<String> _typesOf(JsonMap property) => switch (property['type']) {
  final String type => {type},
  final List<Object?> types => types.whereType<String>().toSet(),
  _ => const {},
};

bool _accepts(JsonMap property, String type) =>
    _typesOf(property).contains(type);

/// Whether [property] of [schema] can be null, as far as the schema says it.
/// When it says nothing, the tool has to judge itself.
///
/// [known] has the answers for the definitions that were looked at, so that
/// each of them is looked at once, however often a schema names it.
bool _allowsNull(JsonMap property, JsonMap schema, [Map<String, bool>? known]) {
  known ??= {};
  bool allows(Object? part) => switch (asJsonMap(part)) {
    final map? => _allowsNull(map, schema, known),
    null => part != false,
  };
  if (_accepts(property, 'null') ||
      property['nullable'] == true ||
      property.containsKey('const') && property['const'] == null) {
    return true;
  }
  final choices = property['enum'];
  if (choices is List && choices.contains(null)) return true;
  for (final name in const ['anyOf', 'oneOf']) {
    if (property[name] case final List<Object?> branches) {
      return branches.any(allows);
    }
  }
  if (property['allOf'] case final List<Object?> parts) {
    return parts.every(allows);
  }
  if (property[r'$ref'] case final String reference) {
    if (known[reference] case final answer?) return answer;
    // For one that leads back to itself.
    known[reference] = true;
    final found = _definition(reference, schema);
    return known[reference] = found == null || allows(found);
  }
  return !const ['type', 'enum', 'const'].any(property.containsKey);
}

/// What a reference such as `#/$defs/Name` stands for.
JsonMap? _definition(String reference, JsonMap schema) {
  if (!reference.startsWith('#/')) return null;
  Object? found = schema;
  for (final part in reference.substring(2).split('/')) {
    found = asJsonMap(found)?[part];
  }
  return asJsonMap(found);
}

/// Whether a name that [schema] does not have may be null. Tools of our own
/// name all they know, and take a null for nothing.
bool _allowsOthersToBeNull(JsonMap schema, JsonMap properties) =>
    switch (schema['additionalProperties']) {
      final Map<Object?, Object?> others => _allowsNull(
        asJsonMap(others) ?? const {},
        schema,
      ),
      true => true,
      false => false,
      _ => properties.isEmpty,
    };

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
