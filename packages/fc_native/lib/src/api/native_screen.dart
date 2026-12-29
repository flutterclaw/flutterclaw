import '../screen.g.dart';
import 'native_exception.dart';
import 'shared_events.dart';

/// Seeing and touching other apps, on Android.
///
/// Nothing but [access], [openAccessSettings], [apps], [openApp] and
/// [openAddress] works before [showControlBar], and nothing after the user ended it. While the user has the
/// phone, what sees or touches fails with [NativeErrorCode.paused].
abstract interface class NativeScreen {
  /// Broadcast.
  Stream<ScreenEvent> get events;

  Future<ScreenAccess> access();

  Future<void> openAccessSettings();

  /// The apps the user allowed, which replace those before. Without this nothing
  /// is read or touched. Forgotten when the bar goes.
  Future<void> allowApps(Set<String> packageNames);

  /// What is on the screen. Fails with [NativeErrorCode.protected] in apps that
  /// agents must not see. [isSettled] waits until what the last action set off
  /// has come to rest, for one and a half seconds at most.
  Future<ScreenSnapshot> snapshot({
    int maxElements = 400,
    bool isSettled = false,
  });

  /// Waits for [most] until something has changed since the last [snapshot].
  /// The system tells it, so nothing asks again and again.
  Future<bool> awaitChange(Duration most);

  /// Its longer side has at most [maxSide] pixels.
  Future<ScreenShot> screenshot({
    int maxSide = 1280,
    int quality = 80,
    List<ScreenMark> marks = const [],
  });

  /// [id] is that of a [ScreenElement] of the last [snapshot].
  /// Every touch names the app the agent has looked at. When another one is in
  /// front by now, it fails with [NativeErrorCode.notFound] and touches nothing.
  Future<void> tapElement(
    int id, {
    required String expectedPackage,
    bool isLong = false,
  });

  Future<void> touch(
    List<ScreenFinger> fingers, {
    required String expectedPackage,
  });

  /// Returns whether the field shows the text now. One for a password takes only
  /// text that [isSecret].
  Future<bool> setText(
    int id,
    String text, {
    required String expectedPackage,
    bool isAdded = false,
    bool isSecret = false,
  });

  Future<ScreenScroll> scroll(
    ScreenDirection direction, {
    required String expectedPackage,
    int? id,
  });

  /// Only the keys that lead away from any app do without [expectedPackage].
  Future<void> press(ScreenKey key, {String? expectedPackage});

  /// Opens [link] in one of the allowed apps.
  Future<void> openLink(String packageName, String link);

  /// Under [showControlBar] it completes when the app is on the screen.
  /// Otherwise it fails with [NativeErrorCode.background] while this app is not
  /// in front, unless it [opensFromAnywhere].
  Future<void> openApp(String packageName);

  /// Under the same conditions. Fails with [NativeErrorCode.notFound] when no app
  /// is made for it.
  Future<void> openAddress(Uri address);

  /// Whether the user has allowed the app to operate others, or to show itself
  /// above them. Android then lets it open something at any time.
  Future<bool> opensFromAnywhere();

  /// Those with an icon, or with [isAll] every one. Some must not be used by
  /// agents, and say so.
  Future<List<ScreenApp>> apps({bool isAll = false});

  /// Fails with [NativeErrorCode.locked] when [showControlBar] would now. Wakes
  /// nothing.
  Future<void> checkUnlocked({bool mayWake = false});

  /// Completes when the user can see it. The screen stays on as long as it is
  /// there. [mayWake] lets it wake a phone that sleeps and has no code, pattern
  /// or finger as its lock; others fail with [NativeErrorCode.locked].
  Future<void> showControlBar({
    required String agentName,
    required String step,
    required ScreenBarLabels labels,
    bool mayWake = false,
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
  Future<void> allowApps(Set<String> packageNames) =>
      calling(() => _api.allowApps([...packageNames]));

  @override
  Future<ScreenSnapshot> snapshot({
    int maxElements = 400,
    bool isSettled = false,
  }) => calling(() => _api.snapshot(maxElements, isSettled));

  @override
  Future<bool> awaitChange(Duration most) =>
      calling(() => _api.awaitChange(most.inMilliseconds));

  @override
  Future<ScreenShot> screenshot({
    int maxSide = 1280,
    int quality = 80,
    List<ScreenMark> marks = const [],
  }) => calling(() => _api.screenshot(maxSide, quality, marks));

  @override
  Future<void> tapElement(
    int id, {
    required String expectedPackage,
    bool isLong = false,
  }) => calling(() => _api.tapElement(id, isLong, expectedPackage));

  @override
  Future<void> touch(
    List<ScreenFinger> fingers, {
    required String expectedPackage,
  }) => calling(() => _api.touch(fingers, expectedPackage));

  @override
  Future<bool> setText(
    int id,
    String text, {
    required String expectedPackage,
    bool isAdded = false,
    bool isSecret = false,
  }) =>
      calling(() => _api.setText(id, text, isAdded, isSecret, expectedPackage));

  @override
  Future<ScreenScroll> scroll(
    ScreenDirection direction, {
    required String expectedPackage,
    int? id,
  }) => calling(() => _api.scroll(id, direction, expectedPackage));

  @override
  Future<void> press(ScreenKey key, {String? expectedPackage}) =>
      calling(() => _api.press(key, expectedPackage));

  @override
  Future<void> openLink(String packageName, String link) =>
      calling(() => _api.openLink(packageName, link));

  @override
  Future<void> openApp(String packageName) =>
      calling(() => _api.openApp(packageName));

  @override
  Future<void> openAddress(Uri address) =>
      calling(() => _api.openAddress('$address'));

  @override
  Future<bool> opensFromAnywhere() =>
      calling(_api.opensFromAnywhere, absent: () => false);

  @override
  Future<List<ScreenApp>> apps({bool isAll = false}) =>
      calling(() => _api.apps(isAll));

  @override
  Future<void> checkUnlocked({bool mayWake = false}) =>
      calling(() => _api.checkUnlocked(mayWake), absent: () {});

  @override
  Future<void> showControlBar({
    required String agentName,
    required String step,
    required ScreenBarLabels labels,
    bool mayWake = false,
  }) => calling(() => _api.showControlBar(agentName, step, labels, mayWake));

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
