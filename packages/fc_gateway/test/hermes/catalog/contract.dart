import 'dart:convert';

import 'package:fc_core/fc_core.dart';

/// The part of the published Hermes contract the catalog is checked against,
/// and as much of JSON Schema as it uses.
final class Contract {
  Contract._(this.methods, this.canonical, this._results, this._schemas);

  factory Contract.parse(String text) {
    final json = jsonDecode(text) as JsonMap;
    return Contract._(
      {...json['methods']! as List<Object?>}.cast<String>(),
      {...json['canonical']! as List<Object?>}.cast<String>(),
      json['results']! as JsonMap,
      json['schemas']! as JsonMap,
    );
  }

  final Set<String> methods;
  final Set<String> canonical;
  final JsonMap _results;
  final JsonMap _schemas;

  /// What is wrong with [result] of [method]. Empty when nothing is.
  List<String> problems(String method, Object? result) =>
      switch (_results[method]) {
        final JsonMap schema => _check(schema, result, method),
        _ => ['$method has no result schema'],
      };

  List<String> _check(JsonMap schema, Object? value, String at) {
    if (schema[r'$ref'] case final String ref) {
      return _check(_schemas[ref.split('/').last]! as JsonMap, value, at);
    }
    if (schema['anyOf'] case final List<Object?> options) {
      final all = [
        for (final option in options.cast<JsonMap>()) _check(option, value, at),
      ];
      return all.any((problems) => problems.isEmpty)
          ? const []
          : all.expand((problems) => problems).toList();
    }
    if (schema.containsKey('const')) {
      return value == schema['const'] ? const [] : ['$at is not the constant'];
    }
    if (schema['enum'] case final List<Object?> allowed) {
      return allowed.contains(value) ? const [] : ['$at: $value not allowed'];
    }
    final matches = switch (schema['type']) {
      'string' => value is String,
      'integer' => value is int,
      'number' => value is num,
      'boolean' => value is bool,
      'null' => value == null,
      'array' => value is List<Object?>,
      'object' => value is Map<String, Object?>,
      _ => true,
    };
    if (!matches) return ['$at is not ${schema['type']}: $value'];
    if (value is List<Object?>) {
      final items = schema['items'];
      return [
        if (items is JsonMap)
          for (final (index, item) in value.indexed)
            ..._check(items, item, '$at[$index]'),
      ];
    }
    if (value is Map<String, Object?>) return _object(schema, value, at);
    return const [];
  }

  List<String> _object(JsonMap schema, JsonMap value, String at) {
    final properties = schema['properties'] as JsonMap? ?? const {};
    final others = schema['additionalProperties'];
    return [
      for (final key in schema['required'] as List<Object?>? ?? const [])
        if (!value.containsKey(key)) '$at.$key is missing',
      for (final MapEntry(:key, value: item) in value.entries)
        if (properties[key] case final JsonMap property)
          ..._check(property, item, '$at.$key')
        else if (others == false)
          '$at.$key is not in the contract'
        else if (others is JsonMap)
          ..._check(others, item, '$at.$key'),
    ];
  }
}
