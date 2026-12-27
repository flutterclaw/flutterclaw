import '../hearing.g.dart';
import 'native_exception.dart';

/// The recognition of the phone, for recordings instead of the microphone.
abstract interface class NativeHearing {
  /// What is said in the sound file at [path], empty when nobody speaks. The
  /// sound stays on the phone. Null when the phone cannot do it: that takes iOS
  /// or Android 13, a recognition that works offline in the language, and the
  /// permission to dictate, which this does not ask for.
  Future<String?> transcribe(String path, {String? language});
}

final class PlatformHearing implements NativeHearing {
  PlatformHearing([HearingHostApi? api]) : _api = api ?? HearingHostApi();

  final HearingHostApi _api;

  @override
  Future<String?> transcribe(String path, {String? language}) =>
      calling(() => _api.transcribe(path, language), absent: () => null);
}
