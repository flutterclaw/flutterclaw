import 'package:fc_runtime/fc_runtime.dart';

final class MemoryStorage implements KeyValueStore {
  final Map<String, String> values = {};

  @override
  String? read(String key) => values[key];

  @override
  void write(String key, String? value) =>
      value == null ? values.remove(key) : values[key] = value;

  @override
  Map<String, String> readAll(String prefix) => {
    for (final entry in values.entries)
      if (entry.key.startsWith(prefix)) entry.key: entry.value,
  };
}
