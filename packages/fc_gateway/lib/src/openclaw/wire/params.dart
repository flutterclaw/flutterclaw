import 'package:fc_core/fc_core.dart';

import 'errors.dart';

/// Reads the parameters of a request and reports what is wrong with them in the
/// words of the reference server.
///
/// Fields nobody reads are ignored, because they come from newer clients. A
/// field that is read must have the right type: an explicit null is a wrong
/// type too, except where [isNull] is asked first.
final class Params {
  Params(this._method, this.values, [this._path = '']);

  /// The `params` of a request. Mobile clients send null for "none".
  factory Params.ofRequest(String method, Object? params) => Params(
    method,
    params == null
        ? const {}
        : asJsonMap(params) ??
              (throw OpenClawError.invalid(
                'invalid $method params: must be object',
              )),
  );

  final String _method;

  /// JSON pointer to this object; empty for the parameters themselves.
  final String _path;
  final JsonMap values;

  bool has(String key) => values.containsKey(key);

  /// Whether [key] was sent as null, which usually clears something.
  bool isNull(String key) => values.containsKey(key) && values[key] == null;

  Object? raw(String key) => values[key];

  /// Refuses the request with [problem], which completes "must …".
  Never refuse(String key, String problem) => throw OpenClawError.invalid(
    'invalid $_method params: at $_path/$key: $problem',
  );

  /// Reports every missing key at once.
  void require(List<String> keys) {
    final where = _path.isEmpty ? '' : 'at $_path: ';
    final missing = [
      for (final key in keys)
        if (!values.containsKey(key))
          "${where}must have required property '$key'",
    ];
    if (missing.isNotEmpty) {
      throw OpenClawError.invalid(
        'invalid $_method params: ${missing.join('; ')}',
      );
    }
  }

  /// [min] and [max] count characters.
  String? str(String key, {int min = 0, int? max}) {
    if (!has(key)) return null;
    final value = values[key];
    if (value is! String) refuse(key, 'must be string');
    if (value.length < min) {
      refuse(key, 'must not have fewer than $min characters');
    }
    if (max != null && value.length > max) {
      refuse(key, 'must not have more than $max characters');
    }
    return value;
  }

  /// A string that is there and, unless [min] is 0, not empty.
  String requireStr(String key, {int min = 1, int? max}) {
    require([key]);
    return str(key, min: min, max: max)!;
  }

  int? integer(String key, {int? min, int? max}) {
    if (!has(key)) return null;
    final value = switch (values[key]) {
      final int v => v,
      final double v when v.isFinite && v == v.truncateToDouble() => v.toInt(),
      _ => refuse(key, 'must be integer'),
    };
    if (min != null && value < min) refuse(key, 'must be >= $min');
    if (max != null && value > max) refuse(key, 'must be <= $max');
    return value;
  }

  num? number(String key) {
    if (!has(key)) return null;
    final value = values[key];
    return value is num ? value : refuse(key, 'must be number');
  }

  bool? boolean(String key) {
    if (!has(key)) return null;
    final value = values[key];
    return value is bool ? value : refuse(key, 'must be boolean');
  }

  bool flag(String key) => boolean(key) ?? false;

  String? oneOf(String key, List<String> allowed) {
    if (!has(key)) return null;
    final value = values[key];
    if (value is! String || !allowed.contains(value)) {
      // The reference lists the first eight.
      final names = [for (final name in allowed.take(8)) '"$name"'].join(', ');
      refuse(key, 'must be one of: $names');
    }
    return value;
  }

  Params? object(String key) {
    if (!has(key)) return null;
    final value = asJsonMap(values[key]);
    return value == null
        ? refuse(key, 'must be object')
        : Params(_method, value, '$_path/$key');
  }

  List<Object?>? list(String key, {int? max}) {
    if (!has(key)) return null;
    final value = values[key];
    if (value is! List<Object?>) refuse(key, 'must be array');
    if (max != null && value.length > max) {
      refuse(key, 'must not have more than $max items');
    }
    return value;
  }

  List<String>? strings(String key, {int? max}) {
    final items = list(key, max: max);
    if (items == null) return null;
    return [
      for (final (i, item) in items.indexed)
        item is String ? item : refuse('$key/$i', 'must be string'),
    ];
  }

  List<Params>? objects(String key, {int? max}) {
    final items = list(key, max: max);
    if (items == null) return null;
    return [
      for (final (i, item) in items.indexed)
        Params(
          _method,
          asJsonMap(item) ?? refuse('$key/$i', 'must be object'),
          '$_path/$key/$i',
        ),
    ];
  }
}
