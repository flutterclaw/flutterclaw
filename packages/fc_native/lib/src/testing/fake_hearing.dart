import '../api/native_hearing.dart';
import '../hearing.g.dart';

final class FakeHearing implements NativeHearing {
  /// What is said in every recording. Null on a phone that cannot listen.
  String? hears;

  final List<({String path, String? language})> asked = [];

  @override
  Future<String?> transcribe(String path, {String? language}) async {
    asked.add((path: path, language: language));
    return hears;
  }

  /// What the phone can recognize.
  HeardLanguages known = HeardLanguages(
    all: const ['de-DE', 'en-US', 'es-ES'],
    offline: const ['en-US'],
  );

  @override
  Future<HeardLanguages> languages() async => known;
}
