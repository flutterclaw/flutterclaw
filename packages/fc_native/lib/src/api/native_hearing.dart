import '../hearing.g.dart';
import 'native_exception.dart';

/// The recognition of the phone, for recordings instead of the microphone.
abstract interface class NativeHearing {
  /// What is said in the sound file at [path], empty when nobody speaks. The
  /// sound stays on the phone. Null when the phone cannot do it: that takes iOS
  /// or Android 13, a recognition that works offline in the language, and the
  /// permission to dictate, which this does not ask for.
  Future<String?> transcribe(String path, {String? language});

  /// Nobody waits for the answer about [path] any more: [transcribe] gives null,
  /// and the next recording has its turn.
  Future<void> cancel(String path);

  /// Where the player of the system can open the sound file at [path]: there, or a
  /// copy that the caller removes. Null for a kind of file the phone does not know.
  Future<String?> playable(String path);

  /// The languages the phone can recognize, for the user to choose from. Turns
  /// no microphone on and asks for no permission.
  Future<HeardLanguages> languages();
}

final class PlatformHearing implements NativeHearing {
  PlatformHearing([HearingHostApi? api]) : _api = api ?? HearingHostApi();

  final HearingHostApi _api;

  @override
  Future<String?> transcribe(String path, {String? language}) =>
      calling(() => _api.transcribe(path, language), absent: () => null);

  @override
  Future<void> cancel(String path) => wishing(() => _api.cancel(path));

  @override
  Future<String?> playable(String path) =>
      calling(() => _api.playable(path), absent: () => path);

  @override
  Future<HeardLanguages> languages() =>
      calling(_api.languages, absent: () => HeardLanguages(all: const []));
}
