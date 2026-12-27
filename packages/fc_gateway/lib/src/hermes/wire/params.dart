import 'package:fc_core/fc_core.dart';

import 'refusals.dart';

/// Type of a parameter.
enum Param {
  text,
  whole,
  number,
  flag,
  list,
  object,

  /// Checked by the handler.
  any;

  bool accepts(Object? value) => switch (this) {
    Param.text => value is String,
    Param.whole => value is int,
    Param.number => value is num && value.isFinite,
    Param.flag => value is bool,
    Param.list => value is List<Object?>,
    Param.object => value is Map<Object?, Object?>,
    Param.any => true,
  };
}

/// Which of the two generations of methods a method belongs to. They refuse bad
/// parameters differently.
enum MethodFamily {
  /// Methods of the session authority: 4001 `invalid_params`, with the names of
  /// all the parameters at fault in `data.fields`.
  canonical,

  /// The older ones: 4000 with a sentence.
  shared,
}

/// The parameters a method takes.
///
/// Like the reference it refuses keys it does not know, because a client that
/// sends one expects something to happen. An optional parameter that is null
/// counts as absent.
final class ParamList {
  const ParamList({this.required = const {}, this.optional = const {}});

  final Map<String, Param> required;
  final Map<String, Param> optional;

  /// Returns [params] without nulls, or throws the refusal of [method].
  JsonMap check(String method, MethodFamily family, JsonMap params) {
    final problems = <String, String>{};
    final clean = <String, Object?>{};
    for (final MapEntry(:key, :value) in params.entries) {
      final type = required[key] ?? optional[key];
      if (type == null) {
        if (family == MethodFamily.shared) throw unknownKey(method, key);
        problems[key] = '';
      } else if (value == null) {
        if (required.containsKey(key)) problems[key] = _expected(type);
      } else if (!type.accepts(value)) {
        problems[key] = _expected(type);
      } else {
        clean[key] = value;
      }
    }
    for (final key in required.keys) {
      if (!params.containsKey(key)) problems[key] = 'Field required';
    }
    if (problems.isEmpty) return clean;
    if (family == MethodFamily.canonical) {
      throw invalidParams(fields: [...problems.keys]);
    }
    final MapEntry(:key, :value) = problems.entries.first;
    throw badParams('invalid params for $method: $key: $value');
  }

  static String _expected(Param type) => switch (type) {
    Param.text => 'Input should be a valid string',
    Param.whole => 'Input should be a valid integer',
    Param.number => 'Input should be a valid number',
    Param.flag => 'Input should be a valid boolean',
    Param.list => 'Input should be a valid list',
    Param.object => 'Input should be a valid dictionary',
    Param.any => 'Field required',
  };
}
