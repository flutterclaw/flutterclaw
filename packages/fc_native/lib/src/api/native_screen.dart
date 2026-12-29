import 'dart:typed_data';

import '../screen.g.dart';
import 'native_exception.dart';
import 'shared_events.dart';

/// Seeing and touching other apps. Only the `full` build for Android has it.
///
/// Nothing but [access], [openAccessSettings], [apps] and [openApp] works before
/// [showControlBar], and nothing after the user ended it. While the user has the
/// phone, what sees or touches fails with [NativeErrorCode.paused].
abstract interface class NativeScreen {
  /// Broadcast.
  Stream<ScreenEvent> get events;

  Future<ScreenAccess> access();

  Future<void> openAccessSettings();

  /// What is on the screen. Fails with [NativeErrorCode.protected] in apps that
  /// agents must not see.
  Future<ScreenSnapshot> snapshot({int maxElements = 200});

  /// A JPEG whose longer side has at most [maxSide] pixels.
  Future<Uint8List> screenshot({int maxSide = 1280, int quality = 80});

  /// [id] is that of a [ScreenElement] of the last [snapshot].
  /// Every touch names the app the agent has looked at. When another one is in
  /// front by now, it fails with [NativeErrorCode.notFound] and touches nothing.
  Future<void> tapElement(int id, {required String expectedPackage});

  Future<void> tap(
    int x,
    int y, {
    required String expectedPackage,
    Duration hold = Duration.zero,
  });

  Future<void> swipe({
    required int fromX,
    required int fromY,
    required int toX,
    required int toY,
    required String expectedPackage,
    Duration duration = const Duration(milliseconds: 300),
  });

  Future<void> setText(int id, String text, {required String expectedPackage});

  /// Only [ScreenKey.enter] needs [expectedPackage].
  Future<void> press(ScreenKey key, {String? expectedPackage});

  /// Under [showControlBar] it completes when the app is on the screen.
  /// Otherwise it works only from this app, and fails with
  /// [NativeErrorCode.background] while that is not in front.
  Future<void> openApp(String packageName);

  /// With those that agents must not use, which say so.
  Future<List<ScreenApp>> apps();

  /// Completes when the user can see it. The screen stays on as long as it is
  /// there.
  Future<void> showControlBar({
    required String agentName,
    required String step,
    required ScreenBarLabels labels,
  });

  Future<void> updateControlBar(String step);

  Future<void> hideControlBar();

  /// Waits while the user has the phone or is asked something, and returns
  /// whether they have used it since the last call. Fails with
  /// [NativeErrorCode.stopped] when it ends.
  Future<bool> awaitTurn();

  /// Whether the user is asked something, there or anywhere else.
  Future<void> waitForUser({required bool isWaiting});

  /// Asks on the bar, where only the user can answer. Fails with
  /// [NativeErrorCode.stopped] while there is no bar. The answer is a
  /// [ScreenQuestionAnswered].
  Future<void> showQuestion(ScreenQuestion question);

  Future<void> hideQuestion(String id);
}

final class PlatformScreen implements NativeScreen {
  PlatformScreen([ScreenHostApi? api]) : _api = api ?? ScreenHostApi();

  final ScreenHostApi _api;
  late final _events = SharedEvents(_api.events);

  @override
  Stream<ScreenEvent> get events => _events.stream;

  @override
  Future<ScreenAccess> access() =>
      calling(_api.access, absent: () => ScreenAccess.unsupported);

  @override
  Future<void> openAccessSettings() => calling(_api.openAccessSettings);

  @override
  Future<ScreenSnapshot> snapshot({int maxElements = 200}) =>
      calling(() => _api.snapshot(maxElements));

  @override
  Future<Uint8List> screenshot({int maxSide = 1280, int quality = 80}) =>
      calling(() => _api.screenshot(maxSide, quality));

  @override
  Future<void> tapElement(int id, {required String expectedPackage}) =>
      calling(() => _api.tapElement(id, expectedPackage));

  @override
  Future<void> tap(
    int x,
    int y, {
    required String expectedPackage,
    Duration hold = Duration.zero,
  }) => calling(() => _api.tap(x, y, hold.inMilliseconds, expectedPackage));

  @override
  Future<void> swipe({
    required int fromX,
    required int fromY,
    required int toX,
    required int toY,
    required String expectedPackage,
    Duration duration = const Duration(milliseconds: 300),
  }) => calling(
    () => _api.swipe(
      fromX,
      fromY,
      toX,
      toY,
      duration.inMilliseconds,
      expectedPackage,
    ),
  );

  @override
  Future<void> setText(
    int id,
    String text, {
    required String expectedPackage,
  }) => calling(() => _api.setText(id, text, expectedPackage));

  @override
  Future<void> press(ScreenKey key, {String? expectedPackage}) =>
      calling(() => _api.press(key, expectedPackage));

  @override
  Future<void> openApp(String packageName) =>
      calling(() => _api.openApp(packageName));

  @override
  Future<List<ScreenApp>> apps() => calling(_api.apps);

  @override
  Future<void> showControlBar({
    required String agentName,
    required String step,
    required ScreenBarLabels labels,
  }) => calling(() => _api.showControlBar(agentName, step, labels));

  @override
  Future<void> updateControlBar(String step) =>
      wishing(() => _api.updateControlBar(step));

  @override
  Future<void> hideControlBar() => wishing(_api.hideControlBar);

  @override
  Future<bool> awaitTurn() => calling(_api.awaitTurn);

  @override
  Future<void> waitForUser({required bool isWaiting}) =>
      wishing(() => _api.waitForUser(isWaiting));

  @override
  Future<void> showQuestion(ScreenQuestion question) =>
      calling(() => _api.showQuestion(question));

  @override
  Future<void> hideQuestion(String id) => wishing(() => _api.hideQuestion(id));
}
