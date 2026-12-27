import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

/// The wake words the gateway keeps for its clients and nodes. The phone does
/// not listen for them itself; it only holds the shared setting.
final class VoiceWake {
  VoiceWake(this._storage);

  static const String _key = 'openclaw.voicewake';
  static const List<String> defaults = ['openclaw', 'claude', 'computer'];

  final KeyValueStore _storage;

  List<String> get triggers {
    final stored = switch (_storage.read(_key)) {
      final text? => tryDecodeJsonObject(text)?['triggers'],
      null => null,
    };
    final words = [
      if (stored is List<Object?>)
        for (final word in stored)
          if (word is String) word,
    ];
    return words.isEmpty ? defaults : words;
  }

  /// Keeps at most 32 words of 64 characters. Nothing left means the defaults.
  List<String> save(List<Object?> words) {
    final kept = [
      for (final word in words)
        if (word is String && word.trim().isNotEmpty) word.trim(),
    ].take(32).map((w) => w.length > 64 ? w.substring(0, 64) : w).toList();
    _storage.write(
      _key,
      jsonEncode({'triggers': kept.isEmpty ? defaults : kept}),
    );
    return triggers;
  }

  /// Where a wake word sends what follows it. Fixed here: the current session.
  JsonMap get routing => const {
    'version': 1,
    'defaultTarget': {'mode': 'current'},
    'routes': <Object?>[],
    'updatedAtMs': 0,
  };
}
