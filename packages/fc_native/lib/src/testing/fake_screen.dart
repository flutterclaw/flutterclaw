import 'dart:async';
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
  ({String agentName, String step, ScreenBarLabels labels})? bar;

  /// What the bar asks.
  ScreenQuestion? question;

  /// The user is asked something somewhere.
  bool isWaiting = false;
  bool _isPaused = false;
  bool _wasUsed = false;
  Completer<void> _turn = Completer()..complete();

  /// The user ends it. [reason] is `stop` or `lock`.
  void end(String reason) {
    _gone();
    _events.add(ScreenControlEnded(reason: reason));
  }

  /// The user touches the screen.
  void pause() {
    _wasUsed = true;
    _isPaused = true;
    _review();
  }

  /// They give it back.
  void goOn() {
    _isPaused = false;
    _review();
  }

  /// They press a button of the [question].
  void answer(String button) {
    final asked = question!;
    question = null;
    _review();
    _events.add(ScreenQuestionAnswered(id: asked.id, button: button));
  }

  bool get _isUsersTurn => _isPaused || isWaiting || question != null;

  void _review() {
    if (_isUsersTurn && bar != null) {
      if (_turn.isCompleted) _turn = Completer();
    } else if (!_turn.isCompleted) {
      _turn.complete();
    }
  }

  void _gone() {
    bar = null;
    question = null;
    isWaiting = false;
    _isPaused = false;
    _wasUsed = false;
    _review();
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
    if (_isUsersTurn) {
      throw const NativeException(NativeErrorCode.paused, 'Not now');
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
    if (bar != null && _isUsersTurn) {
      throw const NativeException(NativeErrorCode.paused, 'Not now');
    }
    actions.add('openApp $packageName');
  }

  @override
  Future<List<ScreenApp>> apps() async => installed;

  @override
  Future<void> showControlBar({
    required String agentName,
    required String step,
    required ScreenBarLabels labels,
  }) async {
    if (allowed != ScreenAccess.on) {
      throw const NativeException(NativeErrorCode.off, 'No access');
    }
    bar = (agentName: agentName, step: step, labels: labels);
  }

  @override
  Future<void> updateControlBar(String step) async {
    if (bar case final shown?) {
      bar = (agentName: shown.agentName, step: step, labels: shown.labels);
    }
  }

  @override
  Future<void> hideControlBar() async => _gone();

  void _checkBar() {
    if (bar == null) {
      throw const NativeException(NativeErrorCode.stopped, 'No control');
    }
  }

  @override
  Future<bool> awaitTurn() async {
    _checkBar();
    await _turn.future;
    _checkBar();
    final wasUsed = _wasUsed;
    _wasUsed = false;
    return wasUsed;
  }

  @override
  Future<void> waitForUser({required bool isWaiting}) async {
    this.isWaiting = isWaiting && bar != null;
    _review();
  }

  @override
  Future<void> showQuestion(ScreenQuestion question) async {
    _checkBar();
    this.question = question;
    _review();
  }

  @override
  Future<void> hideQuestion(String id) async {
    if (question?.id == id) question = null;
    _review();
  }
}
