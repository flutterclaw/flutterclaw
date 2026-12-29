import 'dart:io';

import '../api/native_exception.dart';
import '../api/native_speech_file.dart';

/// Writes the text itself where the sound would be.
final class FakeSpeechFile implements NativeSpeechFile {
  /// What was asked for, in order.
  final List<({String text, String? voiceId, String language, double speed})>
  written = [];

  /// Set it to have every file fail, as a phone without a voice would.
  NativeException? problem;

  @override
  Future<void> write(
    String text,
    String path, {
    String? voiceId,
    required String language,
    double speed = 1,
  }) async {
    if (problem case final problem?) throw problem;
    written.add((
      text: text,
      voiceId: voiceId,
      language: language,
      speed: speed,
    ));
    await File(path).writeAsString(text);
  }
}
