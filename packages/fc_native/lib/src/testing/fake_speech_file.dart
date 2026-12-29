import 'dart:io';

import '../api/native_exception.dart';
import '../api/native_speech_file.dart';

/// Writes the text itself where the sound would be.
final class FakeSpeechFile implements NativeSpeechFile {
  /// What was asked for, in order.
  final List<({String text, String? voiceId, String language, double speed})>
  written = [];

  /// What is in a file of Opus. Null on a phone that writes none.
  List<int>? opusFile;

  /// Set it to have every file fail, as a phone without a voice would.
  NativeException? problem;

  @override
  Future<void> write(
    String text,
    String path, {
    String? voiceId,
    required String language,
    double speed = 1,
    bool opus = false,
  }) async {
    if (problem case final problem?) throw problem;
    if (opus) {
      final sound = opusFile;
      if (sound == null) throw const NativeException.unsupported('No Opus');
      await File(path).writeAsBytes(sound);
      return;
    }
    written.add((
      text: text,
      voiceId: voiceId,
      language: language,
      speed: speed,
    ));
    await File(path).writeAsString(text);
  }
}
