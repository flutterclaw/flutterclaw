import '../intents.g.dart';
import 'native_exception.dart';

/// Pages of other apps that open with an intent. Android only.
///
/// Nothing leads back into this app: that fails with
/// [NativeErrorCode.protected].
abstract interface class NativeIntents {
  /// The app that would open. Fails with [NativeErrorCode.notFound] when none
  /// does what is wanted.
  Future<IntentTarget> resolve(PageIntent intent);

  /// Starts [expectedPackage] and no other. Only while the app is on screen.
  Future<void> start(PageIntent intent, {required String expectedPackage});

  /// The pages of an app that others may start.
  Future<List<IntentPage>> pages(String packageName);
}

final class PlatformIntents implements NativeIntents {
  PlatformIntents([IntentsHostApi? api]) : _api = api ?? IntentsHostApi();

  final IntentsHostApi _api;

  @override
  Future<IntentTarget> resolve(PageIntent intent) =>
      calling(() => _api.resolve(intent));

  @override
  Future<void> start(PageIntent intent, {required String expectedPackage}) =>
      calling(() => _api.start(intent, expectedPackage));

  @override
  Future<List<IntentPage>> pages(String packageName) =>
      calling(() => _api.pages(packageName));
}
