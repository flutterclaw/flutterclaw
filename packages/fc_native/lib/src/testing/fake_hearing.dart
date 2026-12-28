import 'dart:async';

import '../api/native_hearing.dart';
import '../hearing.g.dart';

final class FakeHearing implements NativeHearing {
  /// What is said in every recording. Null on a phone that cannot listen.
  String? hears;

  /// Whether a recording takes until somebody gives it up.
  bool isSlow = false;

  final List<({String path, String? language})> asked = [];
  final Map<String, Completer<String?>> _waiting = {};

  /// Whether a slow recording is still being heard.
  bool get isListening => _waiting.isNotEmpty;

  @override
  Future<String?> transcribe(String path, {String? language}) async {
    asked.add((path: path, language: language));
    if (!isSlow) return hears;
    return (_waiting[path] ??= Completer()).future;
  }

  @override
  Future<void> cancel(String path) async =>
      _waiting.remove(path)?.complete(null);

  /// Whether the player opens any file. Otherwise it knows none.
  bool playsAll = true;

  @override
  Future<String?> playable(String path) async => playsAll ? path : null;

  /// What the phone can recognize.
  HeardLanguages known = HeardLanguages(
    all: const ['de-DE', 'en-US', 'es-ES'],
    offline: const ['en-US'],
  );

  @override
  Future<HeardLanguages> languages() async => known;
}
