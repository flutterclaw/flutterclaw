import 'dart:convert';

import 'text/whole_characters.dart';

/// A decoded JSON object.
typedef JsonMap = Map<String, Object?>;

/// Lenient readers for untrusted JSON.
///
/// Peers are newer or older than we are, so a missing key, an explicit null
/// and a value of the wrong type all read as "absent". Code that must reject a
/// malformed value uses the `require` variants, which throw [JsonShapeError].
extension JsonRead on Map<String, Object?> {
  String? str(String key) => switch (this[key]) {
    final String v => v,
    _ => null,
  };

  /// Like [str], but an empty or blank string also reads as absent.
  String? text(String key) {
    final v = str(key);
    return v == null || v.trim().isEmpty ? null : v;
  }

  int? integer(String key) => switch (this[key]) {
    final int v => v,
    final double v when v.isFinite && v == v.truncateToDouble() => v.toInt(),
    final String v => int.tryParse(v),
    _ => null,
  };

  double? number(String key) => switch (this[key]) {
    final num v => v.toDouble(),
    final String v => double.tryParse(v),
    _ => null,
  };

  bool? boolean(String key) => switch (this[key]) {
    final bool v => v,
    _ => null,
  };

  bool flag(String key, {bool orElse = false}) => boolean(key) ?? orElse;

  JsonMap? object(String key) => asJsonMap(this[key]);

  /// The list at [key], or an empty one.
  List<Object?> list(String key) => switch (this[key]) {
    final List<Object?> v => v,
    _ => const [],
  };

  /// The objects of the list at [key]; elements that are not objects are
  /// dropped.
  List<JsonMap> objects(String key) => [
    for (final item in list(key)) ?asJsonMap(item),
  ];

  /// The strings of the list at [key]; other elements are dropped.
  List<String> strings(String key) => [
    for (final item in list(key))
      if (item is String) item,
  ];

  String requireStr(String key) =>
      str(key) ?? (throw JsonShapeError(key, 'a string'));

  int requireInt(String key) =>
      integer(key) ?? (throw JsonShapeError(key, 'an integer'));

  JsonMap requireObject(String key) =>
      object(key) ?? (throw JsonShapeError(key, 'an object'));
}

/// [value] as a JSON object, or null if it is something else.
JsonMap? asJsonMap(Object? value) => switch (value) {
  final JsonMap v => v,
  final Map<Object?, Object?> v => {
    for (final e in v.entries) '${e.key}': e.value,
  },
  _ => null,
};

/// What the JSON [text] of another program says, [withoutHalves] of characters.
Object? decodeJson(String text) {
  final value = jsonDecode(text);
  // Only such a code can stand for a half.
  return text.contains(r'\ud') || text.contains(r'\uD')
      ? _withoutHalves(value)
      : value;
}

/// [value] as JSON for another program, [withoutHalves] of characters.
String encodeJson(Object? value) {
  final text = jsonEncode(value);
  // A half is written as a code, and a whole character as it is.
  return text.contains(r'\ud') ? jsonEncode(_withoutHalves(value)) : text;
}

Object? _withoutHalves(Object? value) => switch (value) {
  final String text => withoutHalves(text),
  final Map<Object?, Object?> map => <String, Object?>{
    for (final MapEntry(:key, :value) in map.entries)
      withoutHalves('$key'): _withoutHalves(value),
  },
  final Iterable<Object?> items => <Object?>[
    for (final item in items) _withoutHalves(item),
  ],
  _ => value,
};

/// Decodes [source] if it is a JSON object, and returns null otherwise.
JsonMap? tryDecodeJsonObject(String? source) {
  if (source == null || source.isEmpty) return null;
  try {
    return asJsonMap(decodeJson(source));
  } on FormatException {
    return null;
  }
}

/// A required field was missing or had the wrong type.
final class JsonShapeError extends FormatException {
  JsonShapeError(this.field, String expected)
    : super('"$field" must be $expected');

  final String field;
}

/// Copies [map] without the entries whose value is null. Peers with closed
/// schemas reject an unexpected null.
JsonMap withoutNulls(Map<String, Object?> map) => {
  for (final e in map.entries)
    if (e.value != null) e.key: e.value,
};

/// Encodes [value] with object keys in sorted order, so equal values always
/// give equal bytes. Used for idempotency digests and prompt-cache stability.
String canonicalJson(Object? value) {
  final out = StringBuffer();
  _writeCanonical(value, out);
  return out.toString();
}

void _writeCanonical(Object? value, StringBuffer out) {
  switch (value) {
    case final Map<Object?, Object?> map:
      final keys = [for (final k in map.keys) '$k']..sort();
      final byName = {for (final e in map.entries) '${e.key}': e.value};
      out.write('{');
      for (var i = 0; i < keys.length; i++) {
        if (i > 0) out.write(',');
        out
          ..write(jsonEncode(keys[i]))
          ..write(':');
        _writeCanonical(byName[keys[i]], out);
      }
      out.write('}');
    case final Iterable<Object?> items:
      out.write('[');
      var first = true;
      for (final item in items) {
        if (!first) out.write(',');
        first = false;
        _writeCanonical(item, out);
      }
      out.write(']');
    default:
      out.write(jsonEncode(value));
  }
}
