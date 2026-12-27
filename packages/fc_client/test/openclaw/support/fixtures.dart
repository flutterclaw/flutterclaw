// Taken from the tests of fc_openclaw.
import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';

/// Reads a JSON object from test/fixtures.
JsonMap fixture(String name) => asJsonMap(
  jsonDecode(File('../fc_openclaw/test/fixtures/$name').readAsStringSync()),
)!;

/// Reads recorded frames, one per line.
List<JsonMap> recording(String name) => [
  for (final line in File(
    '../fc_openclaw/test/fixtures/$name',
  ).readAsLinesSync())
    if (line.isNotEmpty) asJsonMap(jsonDecode(line))!,
];

/// The gateway's own schemas of the requests this package sends.
final class RequestSchemas {
  RequestSchemas._(this._methods);

  static final RequestSchemas instance = RequestSchemas._(
    fixture('request_schemas.json').requireObject('methods'),
  );

  final JsonMap _methods;

  bool knows(String method) => _methods.containsKey(method);

  /// What is wrong with [params]; empty if the gateway would accept them.
  /// Checks a decoded copy, as the gateway sees it.
  List<String> check(String method, JsonMap params) {
    final problems = <String>[];
    _check(_methods[method], params, r'$', problems);
    return problems;
  }

  static void _check(Object? schema, Object? value, String at, List<String> p) {
    final s = asJsonMap(schema);
    if (s == null) return;
    final anyOf = s.list('anyOf');
    if (anyOf.isNotEmpty) {
      final results = [
        for (final option in anyOf) <String>[]..also(_check, option, value, at),
      ]..sort((a, b) => a.length.compareTo(b.length));
      if (results.first.isNotEmpty) p.addAll(results.first);
    }
    for (final part in s.list('allOf')) {
      _check(part, value, at, p);
    }
    if (s.containsKey('const') && s['const'] != value) p.add('$at: const');
    if (s['enum'] case final List<Object?> values
        when !values.contains(value)) {
      p.add('$at: "$value" is not one of $values');
    }
    switch (s['type']) {
      case 'object':
        _checkObject(s, value, at, p);
      case 'array':
        if (value is! List) {
          p.add('$at: no array');
          return;
        }
        if (value.length < (s.integer('minItems') ?? 0)) p.add('$at: too few');
        for (final (i, item) in value.indexed) {
          _check(s['items'], item, '$at[$i]', p);
        }
      case 'string':
        if (value is! String) {
          p.add('$at: no string');
          return;
        }
        if (value.length < (s.integer('minLength') ?? 0)) p.add('$at: short');
        final pattern = s.str('pattern');
        if (pattern != null && !RegExp(pattern).hasMatch(value)) {
          p.add('$at: does not match $pattern');
        }
      case 'integer' || 'number':
        if (value is! num || (s['type'] == 'integer' && value is! int)) {
          p.add('$at: no ${s['type']}');
          return;
        }
        if (value < (s.number('minimum') ?? value)) p.add('$at: too small');
        if (value > (s.number('maximum') ?? value)) p.add('$at: too large');
      case 'boolean' when value is! bool:
        p.add('$at: no boolean');
      case 'null' when value != null:
        p.add('$at: not null');
    }
  }

  static void _checkObject(
    JsonMap s,
    Object? value,
    String at,
    List<String> p,
  ) {
    if (value is! Map) {
      p.add('$at: no object');
      return;
    }
    for (final name in s.strings('required')) {
      if (!value.containsKey(name)) p.add('$at: $name is missing');
    }
    final properties = s.object('properties') ?? const {};
    final patterns = s.object('patternProperties') ?? const {};
    for (final MapEntry(:key, value: member) in value.entries) {
      final known =
          properties[key] ??
          patterns.entries
              .where((e) => RegExp(e.key).hasMatch('$key'))
              .firstOrNull
              ?.value;
      if (known != null) {
        _check(known, member, '$at.$key', p);
      } else if (s['additionalProperties'] == false) {
        p.add('$at: $key is unknown');
      } else {
        _check(s['additionalProperties'], member, '$at.$key', p);
      }
    }
  }
}

extension on List<String> {
  void also(
    void Function(Object?, Object?, String, List<String>) check,
    Object? schema,
    Object? value,
    String at,
  ) => check(schema, value, at, this);
}
