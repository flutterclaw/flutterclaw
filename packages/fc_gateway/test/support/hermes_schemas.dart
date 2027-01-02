import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';

/// The published schemas of `hermes-gateway-v1`, reduced to what this gateway
/// serves, and as much of JSON Schema as they use.
///
/// The document and the servers disagree here and there. `measured` lists what
/// recorded servers send although the document forbids it, and `learned` holds
/// shapes taken from recordings where the document has none.
final class HermesSchemas {
  HermesSchemas._(this._json)
    : _measured = {..._json.list('measured').cast<String>()};

  static final HermesSchemas shared = HermesSchemas._(
    jsonDecode(File('test/hermes/schema/hermes_schema.json').readAsStringSync())
        as JsonMap,
  );

  /// What is ours: see `docs/architecture/hermes.md`. Newer versions of the
  /// document have `effect` and `file_diff`, and Hermes itself sends the
  /// `reason` of a question that closed without an answer. The clients of Hermes read what
  /// they know and ignore the rest.
  static final RegExp _added = RegExp(
    r'^extra (?:'
    r'(?:event approval\.request|.*prompts\[\])\.'
    r'(?:tool_name|tool_action|tool_content|path|host|runs_on|can_be_undone'
    r'|covers|effect|file_diff)'
    r'|event message\.start\.user_row_id'
    r'|event message\.complete\.(?:answered|pictures)'
    r'|event status\.update\.(?:waits_for|retry_at)'
    r'|event (?:approval|clarify)\.settled\.(?:reason|choice|answered_by)'
    r'|request clarify\.prompt_id'
    r'|.*messages\[\]\.(?:turn_id|is_error|row_kind)'
    r'|result session\.resume\.turn_id'
    r'|(?:result .*\.info|event session\.info)\.'
    r'(?:deliver_to|context_summary_at)'
    r')$',
  );

  final JsonMap _json;
  final Set<String> _measured;

  Iterable<String> get methods => _json.object('methods')!.keys;

  JsonMap paramsOf(String method) =>
      _json.object('methods')!.object(method)!.object('params')!;

  bool isCanonical(String method) =>
      _json.object('methods')!.object(method)!.flag('canonical');

  /// What is wrong with [result] of [method]. Empty when nothing is, or when
  /// the document does not know the method.
  List<String> resultProblems(String method, Object? result) {
    final entry = _json.object('methods')!.object(method);
    final published = entry?.object('result') ?? const {};
    final schema = published.isEmpty
        ? _json.object('learned')!.object('results')!.object(method)
        : published;
    return schema == null ? const [] : _judge(schema, result, 'result $method');
  }

  /// Null when neither the document nor a recording has the event.
  List<String>? eventProblems(String type, Object? payload) {
    final schema =
        _json.object('events')!.object(type) ??
        _json.object('learned')!.object('events')!.object(type);
    return schema == null ? null : _judge(schema, payload, 'event $type');
  }

  List<String> requestProblems(String method, Object? params) {
    final schema = _json.object('requests')!.object(method)?.object('params');
    return schema == null
        ? ['$method is no request of the server']
        : _judge(schema, params, 'request $method');
  }

  List<String> _judge(JsonMap schema, Object? value, String at) => [
    for (final problem in _check(schema, value, at, schema))
      if (!_measured.contains(problem) && !_added.hasMatch(problem)) problem,
  ];

  List<String> _check(JsonMap schema, Object? value, String at, JsonMap root) {
    if (schema[r'$ref'] case final String reference) {
      final name = reference.split('/').last;
      return _check(root.object(r'$defs')!.object(name)!, value, at, root);
    }
    if (schema['anyOf'] ?? schema['oneOf'] case final List<Object?> options) {
      List<String>? best;
      for (final option in options.cast<JsonMap>()) {
        final problems = _check(option, value, at, root);
        if (problems.isEmpty) return const [];
        if (best == null || problems.length < best.length) best = problems;
      }
      return best!;
    }
    if (schema.containsKey('const') && value != schema['const']) {
      return ['const $at'];
    }
    if (schema['enum'] case final List<Object?> allowed
        when !allowed.contains(value)) {
      return ['enum $at $value'];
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
    if (!matches) return ['type $at'];
    return switch (value) {
      final num number => [
        if (number < (schema.number('minimum') ?? number)) 'minimum $at',
        if (number > (schema.number('maximum') ?? number)) 'maximum $at',
      ],
      final String text => [
        if (text.length < (schema.integer('minLength') ?? 0)) 'minLength $at',
        if (text.length > (schema.integer('maxLength') ?? text.length))
          'maxLength $at',
        if (schema.str('pattern') case final pattern?
            when !RegExp(pattern).hasMatch(text))
          'pattern $at',
      ],
      final Map<String, Object?> map => _checkMap(schema, map, at, root),
      final List<Object?> list => [
        if (list.length > (schema.integer('maxItems') ?? list.length))
          'maxItems $at',
        if (schema.object('items') case final items?)
          for (final item in list) ..._check(items, item, '$at[]', root),
      ],
      _ => const [],
    };
  }

  List<String> _checkMap(
    JsonMap schema,
    Map<String, Object?> map,
    String at,
    JsonMap root,
  ) {
    final known = schema.object('properties') ?? const {};
    final others = schema['additionalProperties'];
    return [
      for (final name in schema.list('required'))
        if (!map.containsKey(name)) 'missing $at.$name',
      for (final MapEntry(:key, :value) in map.entries)
        if (known.object(key) case final property?)
          ..._check(property, value, '$at.$key', root)
        else if (asJsonMap(others) case final rest?)
          ..._check(rest, value, '$at.*', root)
        else if (others == false)
          'extra $at.$key',
    ];
  }
}
