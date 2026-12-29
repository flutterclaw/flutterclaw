import 'dart:typed_data';

import '../api/native_exception.dart';
import '../api/native_screen.dart';
import '../screen.g.dart';
import 'fake_events.dart';

final class FakeScreen implements NativeScreen {
  final _events = FakeEvents<ScreenEvent>();

  ScreenAccess allowed = ScreenAccess.on;
  ScreenSnapshot view = ScreenSnapshot(
    packageName: 'com.example.mail',
    appName: 'Mail',
    width: 1080,
    height: 2400,
    elements: const [],
    wasTruncated: false,
  );
  Uint8List picture = Uint8List(0);
  List<ScreenApp> installed = const [];

  /// Whether an app can be opened although no agent has control.
  bool isAppOnScreen = true;

  /// Thrown by everything that needs the screen, such as an app that agents
  /// must not see.
  NativeException? obstacle;

  /// What was done, in words: `tapElement 3`, `press back`.
  final List<String> actions = [];

  /// Null while no agent has control.
  ({String agentName, String step, String stopLabel})? bar;

  /// The user takes over. [reason] is `stop`, `touch` or `lock`.
  void end(String reason) {
    bar = null;
    _events.add(ScreenControlEnded(reason: reason));
  }

  void setAccess(ScreenAccess access) {
    allowed = access;
    _events.add(ScreenAccessChanged(access: access));
  }

  void _check() {
    if (allowed != ScreenAccess.on) {
      throw const NativeException(NativeErrorCode.off, 'No access');
    }
    if (bar == null) {
      throw const NativeException(NativeErrorCode.stopped, 'No control');
    }
    if (obstacle case final obstacle?) throw obstacle;
  }

  void _act(String action, {required String? on}) {
    _check();
    if (on != view.packageName) {
      throw const NativeException(NativeErrorCode.notFound, 'Another app');
    }
    actions.add(action);
  }

  @override
  Stream<ScreenEvent> get events => _events.stream;

  @override
  Future<ScreenAccess> access() async => allowed;

  /// How often the page with the switch was opened.
  int visits = 0;

  @override
  Future<void> openAccessSettings() async => visits++;

  @override
  Future<ScreenSnapshot> snapshot({int maxElements = 200}) async {
    _check();
    return view;
  }

  @override
  Future<Uint8List> screenshot({int maxSide = 1280, int quality = 80}) async {
    _check();
    return picture;
  }

  @override
  Future<void> tapElement(int id, {required String expectedPackage}) async =>
      _act('tapElement $id', on: expectedPackage);

  @override
  Future<void> tap(
    int x,
    int y, {
    required String expectedPackage,
    Duration hold = Duration.zero,
  }) async => _act('tap $x $y ${hold.inMilliseconds}', on: expectedPackage);

  @override
  Future<void> swipe({
    required int fromX,
    required int fromY,
    required int toX,
    required int toY,
    required String expectedPackage,
    Duration duration = const Duration(milliseconds: 300),
  }) async => _act('swipe $fromX $fromY $toX $toY', on: expectedPackage);

  @override
  Future<void> setText(
    int id,
    String text, {
    required String expectedPackage,
  }) async => _act('setText $id $text', on: expectedPackage);

  @override
  Future<void> press(ScreenKey key, {String? expectedPackage}) async => _act(
    'press ${key.name}',
    on: key == ScreenKey.enter ? expectedPackage : view.packageName,
  );

  @override
  Future<void> openApp(String packageName) async {
    if (bar == null && !isAppOnScreen) {
      throw const NativeException(NativeErrorCode.background, 'Not in front');
    }
    actions.add('openApp $packageName');
  }

  @override
  Future<List<ScreenApp>> apps() async => installed;

  @override
  Future<void> showControlBar({
    required String agentName,
    required String step,
    required String stopLabel,
  }) async {
    if (allowed != ScreenAccess.on) {
      throw const NativeException(NativeErrorCode.off, 'No access');
    }
    bar = (agentName: agentName, step: step, stopLabel: stopLabel);
  }

  @override
  Future<void> updateControlBar(String step) async {
    if (bar case final shown?) {
      bar = (
        agentName: shown.agentName,
        step: step,
        stopLabel: shown.stopLabel,
      );
    }
  }

  @override
  Future<void> hideControlBar() async => bar = null;
}
