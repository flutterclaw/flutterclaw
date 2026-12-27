import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../../server/request.dart';
import 'rest_error.dart';

/// Query parameters with the types and the 422 answers of Hermes' web server.
extension QueryInput on GatewayRequest {
  /// Null when the parameter is absent or empty.
  String? queryText(String name) {
    final value = query[name];
    return value == null || value.isEmpty ? null : value;
  }

  int queryInt(String name, int fallback, {int? min, int? max}) =>
      queryIntOrNull(name, min: min, max: max) ?? fallback;

  int? queryIntOrNull(String name, {int? min, int? max}) {
    final raw = query[name];
    if (raw == null) return null;
    final value =
        int.tryParse(raw.trim()) ??
        (throw invalidInput(
          'int_parsing',
          ['query', name],
          'Input should be a valid integer, unable to parse string as an '
              'integer',
          input: raw,
        ));
    if (min != null && value < min) {
      throw invalidInput(
        'greater_than_equal',
        ['query', name],
        'Input should be greater than or equal to $min',
        input: raw,
      );
    }
    if (max != null && value > max) {
      throw invalidInput(
        'less_than_equal',
        ['query', name],
        'Input should be less than or equal to $max',
        input: raw,
      );
    }
    return value;
  }

  bool queryBool(String name, {bool fallback = false}) {
    final raw = query[name];
    if (raw == null) return fallback;
    return switch (raw.trim().toLowerCase()) {
      '1' || 'true' || 't' || 'yes' || 'y' || 'on' => true,
      '0' || 'false' || 'f' || 'no' || 'n' || 'off' => false,
      _ => throw invalidInput(
        'bool_parsing',
        ['query', name],
        'Input should be a valid boolean, unable to interpret input',
        input: raw,
      ),
    };
  }

  String requireQuery(String name) =>
      query[name] ??
      (throw invalidInput('missing', ['query', name], 'Field required'));

  /// A comma separated parameter, without the empty parts.
  List<String> queryCsv(String name) => [
    for (final part in (query[name] ?? '').split(','))
      if (part.trim().isNotEmpty) part.trim(),
  ];
}

/// The JSON object a client sent, read field by field. A missing or mistyped
/// field ends the request with the 422 answer of Hermes.
final class RestBody {
  const RestBody(this.json);

  /// Reads the body of [request]. An empty body is an empty object.
  static Future<RestBody> read(
    GatewayRequest request, {
    int limit = 1 << 20,
  }) async {
    final bytes = await request.readBody(limit: limit);
    if (bytes.isEmpty) return const RestBody({});
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      throw invalidInput('json_invalid', ['body', 0], 'JSON decode error');
    }
    return RestBody(
      asJsonMap(decoded) ??
          (throw invalidInput('model_attributes_type', [
            'body',
          ], 'Input should be a valid dictionary or object')),
    );
  }

  final JsonMap json;

  bool has(String name) => json.containsKey(name);

  String requireString(String name) {
    if (!has(name)) _missing(name);
    return string(name) ?? _mistyped(name, 'string');
  }

  String? string(String name) => switch (json[name]) {
    null => null,
    final String value => value,
    _ => _mistyped(name, 'string'),
  };

  bool requireBoolean(String name) {
    if (!has(name)) _missing(name);
    return boolean(name) ?? _mistyped(name, 'bool');
  }

  bool? boolean(String name) => switch (json[name]) {
    null => null,
    final bool value => value,
    _ => _mistyped(name, 'bool'),
  };

  int? integer(String name) => switch (json[name]) {
    null => null,
    final int value => value,
    _ => _mistyped(name, 'int'),
  };

  List<Object?>? list(String name) => switch (json[name]) {
    null => null,
    final List<Object?> value => value,
    _ => _mistyped(name, 'list'),
  };

  JsonMap requireMap(String name) {
    if (!has(name)) _missing(name);
    return map(name) ?? _mistyped(name, 'dict');
  }

  JsonMap? map(String name) => switch (json[name]) {
    null => null,
    final value => asJsonMap(value) ?? _mistyped(name, 'dict'),
  };

  List<String>? strings(String name) {
    final value = json[name];
    if (value == null) return null;
    if (value is! List<Object?> || value.any((item) => item is! String)) {
      _mistyped(name, 'list');
    }
    return value.cast<String>();
  }

  Never _missing(String name) =>
      throw invalidInput('missing', ['body', name], 'Field required');

  Never _mistyped(String name, String type) => throw invalidInput(
    '${type}_type',
    ['body', name],
    'Input should be a valid ${_typeNames[type] ?? type}',
  );

  static const Map<String, String> _typeNames = {
    'bool': 'boolean',
    'int': 'integer',
    'dict': 'dictionary',
  };
}
