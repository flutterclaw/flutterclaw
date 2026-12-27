import 'package:fc_core/fc_core.dart';

/// Readers for the shapes that only Hermes uses.
extension HermesJson on JsonMap {
  /// Epoch seconds as a UTC instant. Zero and negative values mean "never" on
  /// this wire and read as absent.
  DateTime? epoch(String key) {
    final seconds = number(key);
    if (seconds == null || !seconds.isFinite || seconds <= 0) return null;
    // Beyond the range of DateTime the value is garbage, not a date.
    if (seconds > 253402300799) return null;
    return dateTimeFromEpochSeconds(seconds);
  }

  /// An ISO 8601 instant, as cron jobs use, in UTC.
  DateTime? isoTime(String key) => DateTime.tryParse(str(key) ?? '')?.toUtc();

  /// A number of seconds as a duration.
  Duration? seconds(String key) {
    final value = number(key);
    // Beyond some thousand years it is garbage, and would overflow.
    if (value == null || !(value.abs() < 1e12)) return null;
    return Duration(microseconds: (value * 1000000).round());
  }

  /// The integers of the list at [key]; other elements are dropped.
  List<int> integers(String key) => [
    for (final item in list(key))
      if (item is int) item,
  ];

  /// An object whose values are lists of strings, such as tools by toolset.
  Map<String, List<String>> stringLists(String key) => {
    for (final e in (object(key) ?? const <String, Object?>{}).entries)
      e.key: [
        if (e.value case final List<Object?> items)
          for (final item in items)
            if (item is String) item,
      ],
  };

  /// An object whose values are strings; other entries are dropped.
  Map<String, String> stringMap(String key) => {
    for (final e in (object(key) ?? const <String, Object?>{}).entries)
      if (e.value case final String value) e.key: value,
  };
}

/// The value of [values] whose name on the wire is [name], or null.
T? wireEnum<T extends Enum>(
  List<T> values,
  String? name,
  String Function(T value) wireName,
) {
  if (name == null) return null;
  for (final value in values) {
    if (wireName(value) == name) return value;
  }
  return null;
}
