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
    isAllowed: true,
    windowId: 1,
    isDialog: false,
    isKeyboardOpen: false,
    width: 1080,
    height: 2400,
    elements: const [],
    windowApps: const [],
    wasTruncated: false,
  );
  ScreenShot picture = ScreenShot(
    jpeg: Uint8List(0),
    width: 576,
    height: 1280,
    isSame: false,
  );

  /// The marks of the last picture.
  List<ScreenMark> marks = const [];

  /// The apps the user allowed. Of others only the name is known.
  Set<String> allowedApps = const {};

  /// What [awaitChange] answers.
  bool changes = true;

  /// Whether a field shows what was written into it.
  bool takesText = true;

  ScreenScroll scrolls = ScreenScroll.moved;
  List<ScreenApp> installed = const [];

  /// Whether an app can be opened although no agent has control.
  bool isAppOnScreen = true;

  /// Whether the user has allowed it to show itself above others.
  bool isAboveOthers = false;

  /// Whether the screen is off, and whether only the user can open its lock.
  bool isAsleep = false;
  bool hasCode = false;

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

  /// They press a button of the [question], or send the [text] of its field.
  void answer(String button, {String? text}) {
    final asked = question!;
    question = null;
    _review();
    _events.add(
      ScreenQuestionAnswered(id: asked.id, button: button, text: text),
    );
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
    allowedApps = const {};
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
  Future<void> allowApps(Set<String> packageNames) async =>
      allowedApps = packageNames;

  /// How often it was waited for a still screen.
  int settled = 0;

  @override
  Future<ScreenSnapshot> snapshot({
    int maxElements = 400,
    bool isSettled = false,
  }) async {
    _check();
    if (isSettled) settled++;
    return view;
  }

  @override
  Future<bool> awaitChange(Duration most) async {
    _check();
    return changes;
  }

  @override
  Future<ScreenShot> screenshot({
    int maxSide = 1280,
    int quality = 80,
    List<ScreenMark> marks = const [],
  }) async {
    _check();
    this.marks = marks;
    return picture;
  }

  @override
  Future<void> tapElement(
    int id, {
    required String expectedPackage,
    bool isLong = false,
  }) async =>
      _act('${isLong ? 'hold' : 'tap'}Element $id', on: expectedPackage);

  @override
  Future<void> touch(
    List<ScreenFinger> fingers, {
    required String expectedPackage,
  }) async => _act(
    [
      'touch',
      for (final it in fingers)
        '${it.fromX},${it.fromY}>${it.toX},${it.toY} '
            '${it.startMillis}+${it.holdMillis}+${it.millis}',
    ].join(' '),
    on: expectedPackage,
  );

  @override
  Future<bool> setText(
    int id,
    String text, {
    required String expectedPackage,
    bool isAdded = false,
    bool isSecret = false,
  }) async {
    final deed = isSecret
        ? 'setSecret'
        : isAdded
        ? 'addText'
        : 'setText';
    _act('$deed $id $text', on: expectedPackage);
    return takesText;
  }

  @override
  Future<ScreenScroll> scroll(
    ScreenDirection direction, {
    required String expectedPackage,
    int? id,
  }) async {
    _act('scroll ${direction.name} $id', on: expectedPackage);
    return scrolls;
  }

  static const Set<ScreenKey> _leaving = {
    ScreenKey.back, ScreenKey.home, ScreenKey.recents, //
    ScreenKey.notifications, ScreenKey.quickSettings, ScreenKey.hideKeyboard,
  };

  @override
  Future<void> press(ScreenKey key, {String? expectedPackage}) async => _act(
    'press ${key.name}',
    on: _leaving.contains(key) ? view.packageName : expectedPackage,
  );

  @override
  Future<void> openLink(String packageName, String link) async {
    _check();
    actions.add('openLink $packageName $link');
  }

  @override
  Future<void> openApp(String packageName) async {
    _checkFront();
    if (bar != null && _isUsersTurn) {
      throw const NativeException(NativeErrorCode.paused, 'Not now');
    }
    actions.add('openApp $packageName');
  }

  void _checkFront() {
    if (bar != null || isAppOnScreen || isAboveOthers) return;
    throw const NativeException(NativeErrorCode.background, 'Not in front');
  }

  @override
  Future<void> openAddress(Uri address) async {
    _checkFront();
    actions.add('openAddress $address');
  }

  @override
  Future<bool> opensFromAnywhere() async => isAboveOthers;

  @override
  Future<List<ScreenApp>> apps({bool isAll = false}) async => [
    for (final app in installed)
      if (isAll || app.hasIcon) app,
  ];

  @override
  Future<void> checkUnlocked({bool mayWake = false}) async {
    if (isAsleep && (!mayWake || hasCode)) {
      throw const NativeException(NativeErrorCode.locked, 'Locked');
    }
  }

  @override
  Future<void> showControlBar({
    required String agentName,
    required String step,
    required ScreenBarLabels labels,
    bool mayWake = false,
  }) async {
    if (allowed != ScreenAccess.on) {
      throw const NativeException(NativeErrorCode.off, 'No access');
    }
    await checkUnlocked(mayWake: mayWake);
    isAsleep = false;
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
