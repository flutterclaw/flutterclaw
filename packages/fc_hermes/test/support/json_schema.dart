import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';

/// Checks a value against the part of JSON Schema that the published Hermes
/// contract uses. An unknown keyword is an error, not a free pass.
final class JsonSchema {
  JsonSchema(this.root);

  final JsonMap root;

  /// What is wrong with [value], one line per problem.
  List<String> problemsOf(Object? value) {
    final problems = <String>[];
    _check(root, value, r'$', problems);
    return problems;
  }

  static const _structure = {r'$ref', r'$defs', 'discriminator', 'properties'};

  JsonMap resolve(JsonMap schema) {
    final ref = schema.str(r'$ref');
    if (ref == null) return schema;
    final name = ref.split('/').last;
    return root.object(r'$defs')?.object(name) ??
        (throw StateError('Missing definition $name'));
  }

  void _check(JsonMap raw, Object? value, String path, List<String> problems) {
    final schema = resolve(raw);
    void fail(String message) => problems.add('$path: $message');
    for (final MapEntry(key: keyword, value: rule) in schema.entries) {
      switch (keyword) {
        case 'type':
          if (!_hasType(value, rule! as String)) fail('is not a $rule');
        case 'const':
          if (value != rule) fail('is not $rule');
        case 'enum':
          if (!(rule! as List).contains(value)) fail('$value is not in $rule');
        case 'anyOf' || 'oneOf':
          final options = [
            for (final option in rule! as List) asJsonMap(option)!,
          ];
          if (!options.any((option) => _matches(option, value))) {
            final near = <String>[];
            for (final option in options) {
              if (_hasSameKind(option, value)) {
                _check(option, value, path, near);
              }
            }
            problems.addAll(near.isEmpty ? ['$path: fits no option'] : near);
          }
        case 'required' when value is Map:
          for (final name in (rule! as List).cast<String>()) {
            if (!value.containsKey(name)) fail('lacks $name');
          }
        case 'additionalProperties' when value is Map:
          final known = schema.object('properties') ?? const {};
          for (final MapEntry(:key, value: field) in value.entries) {
            if (known.containsKey(key)) continue;
            if (rule == false) {
              fail('has the unknown field $key');
            } else if (asJsonMap(rule) case final JsonMap inner) {
              _check(inner, field, '$path.$key', problems);
            }
          }
        case 'items' when value is List:
          for (var i = 0; i < value.length; i++) {
            _check(asJsonMap(rule)!, value[i], '$path[$i]', problems);
          }
        case 'minLength' when value is String:
          if (value.length < (rule! as num)) fail('is too short');
        case 'maxLength' when value is String:
          if (value.length > (rule! as num)) fail('is too long');
        case 'pattern' when value is String:
          if (!RegExp(rule! as String).hasMatch(value)) fail('is not $rule');
        case 'minimum' when value is num:
          if (value < (rule! as num)) fail('is below $rule');
        case 'maximum' when value is num:
          if (value > (rule! as num)) fail('is above $rule');
        case 'minItems' when value is List:
          if (value.length < (rule! as num)) fail('has too few items');
        case 'maxItems' when value is List:
          if (value.length > (rule! as num)) fail('has too many items');
        case 'maxProperties' when value is Map:
          if (value.length > (rule! as num)) fail('has too many fields');
        case 'required' ||
            'additionalProperties' ||
            'items' ||
            'minLength' ||
            'maxLength' ||
            'pattern' ||
            'minimum' ||
            'maximum' ||
            'minItems' ||
            'maxItems' ||
            'maxProperties':
        case _ when _structure.contains(keyword):
          break;
        default:
          throw UnsupportedError('Keyword $keyword at $path');
      }
    }
    if (value is Map) {
      final fields = schema.object('properties') ?? const {};
      for (final MapEntry(:key, value: rule) in fields.entries) {
        if (value.containsKey(key)) {
          _check(asJsonMap(rule)!, value[key], '$path.$key', problems);
        }
      }
    }
  }

  bool _matches(JsonMap schema, Object? value) {
    final problems = <String>[];
    _check(schema, value, '', problems);
    return problems.isEmpty;
  }

  bool _hasSameKind(JsonMap option, Object? value) {
    final type = resolve(option).str('type');
    return type != null && _hasType(value, type);
  }

  static bool _hasType(Object? value, String type) => switch (type) {
    'string' => value is String,
    'integer' => value is int || (value is double && value == value.round()),
    'number' => value is num,
    'boolean' => value is bool,
    'object' => value is Map,
    'array' => value is List,
    'null' => value == null,
    _ => throw UnsupportedError('Type $type'),
  };

  /// A value this schema allows. With [isFull] every optional field is there,
  /// otherwise only what must be.
  Object? sample({bool isFull = false}) =>
      _sample(root, isFull: isFull, depth: 0);

  Object? _sample(JsonMap raw, {required bool isFull, required int depth}) {
    final schema = resolve(raw);
    if (schema.containsKey('const')) return schema['const'];
    if (schema['enum'] case final List<Object?> values) return values.first;
    final options = schema.objects('anyOf') + schema.objects('oneOf');
    if (options.isNotEmpty) {
      if (!isFull || depth > 5) {
        for (final option in options) {
          if (option.str('type') == 'null') return null;
        }
      }
      return _sample(options.first, isFull: isFull, depth: depth);
    }
    switch (schema.str('type')) {
      case 'string':
        final least = schema.integer('minLength') ?? 0;
        return 'text'.padRight(least, 'x');
      case 'integer' || 'number':
        return schema.number('minimum') ?? 1;
      case 'boolean':
        return true;
      case 'null':
        return null;
      case 'array':
        final item = schema.object('items');
        final count = schema.integer('minItems') ?? (isFull ? 1 : 0);
        return [
          if (item != null && depth < 8)
            for (var i = 0; i < count; i++)
              _sample(item, isFull: isFull, depth: depth + 1),
        ];
      case 'object' || null when schema.containsKey('properties'):
        final required = schema.strings('required');
        return <String, Object?>{
          for (final MapEntry(:key, :value)
              in schema.object('properties')!.entries)
            if (required.contains(key) || (isFull && depth < 6))
              key: _sample(asJsonMap(value)!, isFull: isFull, depth: depth + 1),
        };
      default:
        return <String, Object?>{};
    }
  }
}

/// The published contract, reduced to what this package uses.
final class HermesContract {
  HermesContract._(this._json);

  static final HermesContract instance = HermesContract._(
    asJsonMap(
      jsonDecode(File('test/fixtures/schemas.json').readAsStringSync()),
    )!,
  );

  final JsonMap _json;

  Iterable<String> get eventNames => _json.object('events')!.keys;

  /// Some events are published without rules for their payload.
  JsonSchema event(String name) =>
      _schema('events', name, 'payload') ?? JsonSchema(const {});

  JsonSchema? params(String method, {required bool isCanonical}) =>
      _method(method, 'params', isCanonical: isCanonical);

  JsonSchema? result(String method, {required bool isCanonical}) =>
      _method(method, 'result', isCanonical: isCanonical);

  JsonSchema serverRequest(String method, String part) =>
      _schema('server_requests', method, part)!;

  /// The canonical gateway answers some methods itself and passes the others
  /// on, so their older rules still hold.
  JsonSchema? _method(String name, String part, {required bool isCanonical}) =>
      (isCanonical ? _schema('canonical', name, part) : null) ??
      _schema('legacy', name, part);

  JsonSchema? _schema(String group, String name, String part) {
    final schema = _json.object(group)?.object(name)?.object(part);
    return schema == null ? null : JsonSchema(schema);
  }
}
