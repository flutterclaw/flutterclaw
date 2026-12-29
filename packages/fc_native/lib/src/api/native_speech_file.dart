import '../speech_file.g.dart';
import 'native_exception.dart';

/// The voice of the phone writing into a file instead of the speaker.
abstract interface class NativeSpeechFile {
  /// Writes [text], spoken, into a new file at [path]: AAC in an MPEG-4 file.
  /// Voice and speed are those for reading aloud.
  Future<void> write(
    String text,
    String path, {
    String? voiceId,
    required String language,
    double speed = 1,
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
  }) => calling(() => _api.write(text, path, voiceId, language, speed));
}
