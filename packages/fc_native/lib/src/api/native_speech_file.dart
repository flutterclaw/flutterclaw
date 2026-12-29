import '../speech_file.g.dart';
import 'native_exception.dart';

/// The voice of the phone writing into a file instead of the speaker.
abstract interface class NativeSpeechFile {
  /// Writes [text], spoken, into a new file at [path]: AAC in an MPEG-4 file, or
  /// with [opus] Opus in an Ogg file, which only Android 10 and later write.
  /// Voice and speed are those for reading aloud.
  Future<void> write(
    String text,
    String path, {
    String? voiceId,
    required String language,
    double speed = 1,
    bool opus = false,
  });
}

final class PlatformSpeechFile implements NativeSpeechFile {
  PlatformSpeechFile([SpeechFileHostApi? api])
    : _api = api ?? SpeechFileHostApi();

  final SpeechFileHostApi _api;

  @override
  Future<void> write(
    String text,
    String path, {
    String? voiceId,
    required String language,
    double speed = 1,
    bool opus = false,
  }) => calling(() => _api.write(text, path, voiceId, language, speed, opus));
}
