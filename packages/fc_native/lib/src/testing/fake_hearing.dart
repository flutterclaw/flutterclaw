import '../api/native_hearing.dart';

final class FakeHearing implements NativeHearing {
  /// What is said in every recording. Null on a phone that cannot listen.
  String? hears;

  final List<({String path, String? language})> asked = [];

  @override
  Future<String?> transcribe(String path, {String? language}) async {
    asked.add((path: path, language: language));
    return hears;
  }
}
