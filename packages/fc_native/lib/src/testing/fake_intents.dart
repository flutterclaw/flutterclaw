import '../api/native_exception.dart';
import '../api/native_intents.dart';
import '../intents.g.dart';

final class FakeIntents implements NativeIntents {
  /// The app that opens for every intent. None does without it.
  IntentTarget? target = IntentTarget(
    packageName: 'com.example.maps',
    name: 'Maps',
    isChoice: false,
  );
  final Map<String, List<IntentPage>> declared = {};
  final List<PageIntent> started = [];
  bool isAppOnScreen = true;

  @override
  Future<IntentTarget> resolve(PageIntent intent) async =>
      target ??
      (throw const NativeException(NativeErrorCode.notFound, 'No app'));

  @override
  Future<void> start(
    PageIntent intent, {
    required String expectedPackage,
  }) async {
    if ((await resolve(intent)).packageName != expectedPackage) {
      throw const NativeException(NativeErrorCode.notFound, 'Another app');
    }
    if (!isAppOnScreen) {
      throw const NativeException(NativeErrorCode.background, 'Not in front');
    }
    started.add(intent);
  }

  @override
  Future<List<IntentPage>> pages(String packageName) async =>
      declared[packageName] ??
      (throw const NativeException(NativeErrorCode.notFound, 'No such app'));
}
