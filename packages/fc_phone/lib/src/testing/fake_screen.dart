import 'dart:async';

import '../phone/ability.dart';
import '../phone/phone_error.dart';
import '../phone/screen_control.dart';
import 'fake_control.dart';

/// The screen of another app, as a test describes it in [view].
///
/// It stands still unless the test changes it. [onAct] lets it react like an
/// app, and [onWait] like one that loads something.
final class FakeScreen implements ScreenControl {
  FakeScreen(this._control);

  final FakeControl _control;

  ScreenView _view = const ScreenView(
    appId: 'com.example.app',
    app: 'Example',
    width: 1080,
    height: 2400,
    elements: [
      ScreenElement(
        id: 1,
        kind: 'button',
        x: 540,
        y: 200,
        text: 'OK',
        isClickable: true,
      ),
      ScreenElement(
        id: 2,
        kind: 'text field',
        x: 540,
        y: 400,
        isEditable: true,
        isClickable: true,
      ),
    ],
  );

  ScreenView get view => _view;

  set view(ScreenView view) {
    _view = view;
    _hasChanged = true;
    _letGo(true);
  }

  /// Hears of everything that touches, types, scrolls or opens a link.
  void Function(PhoneCall call)? onAct;

  /// Called instead of waiting for a change, which has come when it sets [view].
  void Function()? onWait;

  bool _hasChanged = false;
  bool _isPictured = false;
  Completer<bool>? _change;

  /// Lets the time of [awaitChange] pass without a change.
  void letTimePass() => _letGo(false);

  void _letGo(bool hasChanged) {
    _isPictured = _isPictured && !hasChanged;
    _change?.complete(hasChanged);
    _change = null;
  }

  /// The apps the user allowed.
  Set<String> allowed = const {};

  /// Whether the app lets itself be pictured.
  bool isSecure = false;

  /// The numbers on the last picture.
  List<ScreenMark> marks = const [];

  /// Whether a field shows what was written into it.
  bool showsText = true;

  /// What [scroll] answers.
  ScreenScroll scrolls = ScreenScroll.impossible;

  /// The agent in control, or null.
  String? agent;
  final List<String> steps = [];
  void Function(ScreenStop why)? _onStopped;

  /// Ends the control as the user does.
  void stopByUser([ScreenStop why = ScreenStop.user]) {
    final stopped = _onStopped;
    agent = null;
    _onStopped = null;
    stopped?.call(why);
    _free();
    _letGo(false);
  }

  /// Whether the user has the phone in their hands.
  bool isPaused = false;

  /// Whether the sign on the screen says that the user is asked something.
  bool isUserAsked = false;
  bool _wasUsed = false;
  Completer<void>? _isFree;

  /// The user touches the screen.
  void pauseByUser() {
    isPaused = _wasUsed = true;
    _letGo(false);
  }

  /// The user gives the phone back.
  void resume() {
    isPaused = false;
    _free();
  }

  void _free() {
    if ((isPaused || isUserAsked) && agent != null) return;
    _isFree?.complete();
    _isFree = null;
  }

  @override
  Future<bool> awaitTurn() async {
    if (agent != null && (isPaused || isUserAsked)) {
      await (_isFree ??= Completer()).future;
    }
    await _act('screen.awaitTurn', const {});
    final wasUsed = _wasUsed;
    _wasUsed = false;
    return wasUsed;
  }

  @override
  Future<void> waitForUser({required bool isWaiting}) async {
    isUserAsked = isWaiting;
    _free();
    if (isWaiting) _letGo(false);
  }

  /// Whether it has a lock that only the user can open.
  bool isLocked = false;

  @override
  Future<void> checkUnlocked() async {
    if (isLocked) {
      throw const PhoneUnavailable(
        Obstacle.needsScreen,
        'The phone is locked.',
      );
    }
  }

  @override
  Future<void> begin({
    required String agent,
    required void Function(ScreenStop why) onStopped,
  }) async {
    await _control.enter(
      'screen.begin',
      arguments: {'agent': agent},
      of: PhoneAbility.screen,
    );
    await checkUnlocked();
    this.agent = agent;
    isPaused = isUserAsked = _wasUsed = false;
    _onStopped = onStopped;
  }

  @override
  Future<void> show(String step) async {
    await _act('screen.show', {'step': step}, isTouch: false);
    steps.add(step);
  }

  @override
  Future<void> end() async {
    await _control.enter('screen.end', of: PhoneAbility.screen);
    agent = null;
    _onStopped = null;
    allowed = const {};
  }

  @override
  Future<void> allow(Set<String> appIds) async => allowed = {...appIds};

  @override
  Future<ScreenView> look({
    int maxElements = 400,
    bool isSettled = false,
  }) async {
    await _act('screen.look', {'isSettled': isSettled});
    _hasChanged = false;
    final isAllowed = allowed.contains(view.appId);
    final elements = isAllowed
        ? view.elements.take(maxElements).toList()
        : const <ScreenElement>[];
    return ScreenView(
      appId: view.appId,
      app: view.app,
      width: view.width,
      height: view.height,
      elements: elements,
      wasCut: view.wasCut || isAllowed && view.elements.length > maxElements,
      isAllowed: isAllowed,
      window: view.window,
      isDialog: view.isDialog,
      isKeyboardOpen: view.isKeyboardOpen,
      windowApps: view.windowApps,
      cares: view.cares,
    );
  }

  @override
  Future<bool> awaitChange(Duration most) async {
    await _act('screen.awaitChange', {'most': most});
    if (_hasChanged) return true;
    if (onWait case final act?) {
      act();
      return _hasChanged;
    }
    final changed = await (_change ??= Completer()).future;
    await _act('screen.awaitChange', {'most': most});
    return changed;
  }

  @override
  Future<ScreenShot?> picture({List<ScreenMark> marks = const []}) async {
    await _act('screen.picture', {'marks': marks.length});
    if (isSecure) return null;
    this.marks = marks;
    final isSame = _isPictured;
    _isPictured = true;
    return ScreenShot(
      _control.file(
        const [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a],
        name: 'screen.png',
        mimeType: 'image/png',
        width: view.width,
        height: view.height,
      ),
      isSame: isSame,
    );
  }

  @override
  Future<void> tapElement(int element, {bool isLong = false}) =>
      _touch('screen.tapElement', {'element': element, 'isLong': isLong});

  @override
  Future<void> touch(List<ScreenFinger> fingers) =>
      _touch('screen.touch', {'fingers': fingers});

  @override
  Future<bool> type(
    int element,
    String text, {
    bool isAdded = false,
    bool isSecret = false,
  }) async {
    await _touch('screen.type', {
      'element': element,
      'text': text,
      'isAdded': isAdded,
      if (isSecret) 'isSecret': true,
    });
    return showsText;
  }

  @override
  Future<ScreenScroll> scroll(ScreenDirection direction, {int? element}) async {
    await _touch('screen.scroll', {'direction': direction, 'element': element});
    return scrolls;
  }

  @override
  Future<void> press(ScreenKey key) => _touch('screen.press', {'key': key});

  @override
  Future<void> openLink(String appId, Uri link) =>
      _touch('screen.openLink', {'app': appId, 'link': '$link'});

  Future<void> _touch(String name, Map<String, Object?> arguments) async {
    await _act(name, arguments);
    onAct?.call(PhoneCall(name, arguments));
  }

  Future<void> _act(
    String name,
    Map<String, Object?> arguments, {
    bool isTouch = true,
  }) async {
    await _control.enter(name, arguments: arguments, of: PhoneAbility.screen);
    if (agent == null) {
      throw const PhoneUnavailable(
        Obstacle.notAllowed,
        'Screen control has not begun or was stopped.',
      );
    }
    if (isTouch && (isPaused || isUserAsked)) throw const ScreenPaused();
  }
}
