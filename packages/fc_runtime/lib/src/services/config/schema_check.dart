import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

/// A value that does not fit the schema.
@immutable
final class SchemaIssue {
  const SchemaIssue(this.path, this.message);

  final List<String> path;
  final String message;

  String get dottedPath => path.join('.');
}

/// Checks [value] against the part of JSON Schema the configuration uses:
/// types, enumerations, bounds, patterns, properties and items. Keys without a
/// schema are allowed.
List<SchemaIssue> checkSchema(
  JsonMap schema,
  Object? value, {
  List<String> path = const [],
}) {
  SchemaIssue issue(String message) => SchemaIssue(path, message);

  final typeIssue = switch (schema.str('type')) {
    'object' when value is! Map<Object?, Object?> => 'must be an object',
    'array' when value is! List<Object?> => 'must be a list',
    'string' when value is! String => 'must be text',
    'boolean' when value is! bool => 'must be true or false',
    'integer' when value is! num || value != value.roundToDouble() =>
      'must be a whole number',
    'number' when value is! num => 'must be a number',
    _ => null,
  };
  if (typeIssue != null) return [issue(typeIssue)];

  final allowed = schema.list('enum');
  if (allowed.isNotEmpty && !allowed.contains(value)) {
    return [issue('must be one of ${allowed.join(', ')}')];
  }
  switch (value) {
    case final num number:
      final low = schema.number('minimum');
      final high = schema.number('maximum');
      return [
        if (low != null && number < low) issue('must be at least ${low.trim}'),
        if (high != null && number > high)
          issue('must be at most ${high.trim}'),
      ];
    case final String text:
      final pattern = schema.str('pattern');
      return [
        if (pattern != null && !RegExp(pattern).hasMatch(text))
          issue(schema.str('patternDescription') ?? 'has the wrong form'),
      ];
    case final List<Object?> items:
      final itemSchema = schema.object('items');
      return [
        if (itemSchema != null)
          for (final (index, item) in items.indexed)
            ...checkSchema(itemSchema, item, path: [...path, '$index']),
      ];
    case final Map<Object?, Object?> map:
      final properties = schema.object('properties') ?? const {};
      final other = schema.object('additionalProperties');
      final names = schema.object('propertyNames');
      return [
        for (final entry in map.entries) ...[
          if (names != null && !properties.containsKey(entry.key))
            ...checkSchema(names, entry.key, path: [...path, '${entry.key}']),
          if (asJsonMap(properties[entry.key]) ?? other case final inner?)
            ...checkSchema(inner, entry.value, path: [...path, '${entry.key}']),
        ],
      ];
    default:
      return const [];
  }
}

/// The defaults of [schema] as a tree; values without one are left out.
JsonMap defaultsOf(JsonMap schema) => {
  for (final entry in (schema.object('properties') ?? const {}).entries)
    if (asJsonMap(entry.value) case final property?)
      if (property.containsKey('default'))
        entry.key: property['default']
      else if (defaultsOf(property) case final inner when inner.isNotEmpty)
        entry.key: inner,
};

/// [stored] on top of [defaults], leaving out what does not fit [schema].
/// Numbers get the type the schema names, because JSON does not distinguish
/// `1` from `1.0` and Dart does.
JsonMap effectiveValues(JsonMap schema, JsonMap stored) {
  final properties = schema.object('properties') ?? const {};
  final result = {...defaultsOf(schema)};
  for (final MapEntry(:key, :value) in stored.entries) {
    final property = asJsonMap(properties[key]);
    final inner = asJsonMap(value);
    if (property == null) {
      result[key] = value;
    } else if (property.str('type') == 'object' && inner != null) {
      final merged = effectiveValues(property, inner);
      final other = property.object('additionalProperties');
      final named = property.object('properties') ?? const {};
      if (other != null) {
        merged.removeWhere(
          (name, value) =>
              !named.containsKey(name) && checkSchema(other, value).isNotEmpty,
        );
      }
      result[key] = merged;
    } else if (checkSchema(property, value).isEmpty) {
      result[key] = switch ((property.str('type'), value)) {
        ('number', final num number) => number.toDouble(),
        ('integer', final num number) => number.toInt(),
        _ => value,
      };
    }
  }
  return result;
}

extension on double {
  /// Without `.0`.
  String get trim => this == roundToDouble() ? '${toInt()}' : '$this';
}
