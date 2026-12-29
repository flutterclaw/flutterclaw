import 'dart:async';

import '../phone/ability.dart';
import '../phone/phone_error.dart';
import '../phone/screen_control.dart';
import 'fake_control.dart';

/// The screen of another app, as a test describes it in [view].
final class FakeScreen implements ScreenControl {
  FakeScreen(this._control);

  final FakeControl _control;

  ScreenView view = const ScreenView(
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
  }

  /// Whether the user has the phone in their hands.
  bool isPaused = false;

  /// Whether the sign on the screen says that the user is asked something.
  bool isUserAsked = false;
  bool _wasUsed = false;
  Completer<void>? _isFree;

  /// The user touches the screen.
  void pauseByUser() => isPaused = _wasUsed = true;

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
  }

  @override
  Future<ScreenView> look({
    int maxElements = 200,
    bool withPicture = false,
  }) async {
    await _act('screen.look', {
      'maxElements': maxElements,
      'withPicture': withPicture,
    });
    final elements = view.elements.take(maxElements).toList();
    return ScreenView(
      appId: view.appId,
      app: view.app,
      width: view.width,
      height: view.height,
      elements: elements,
      wasCut: view.wasCut || view.elements.length > elements.length,
      picture: withPicture
          ? _control.file(
              const [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a],
              name: 'screen.png',
              mimeType: 'image/png',
              width: view.width,
              height: view.height,
            )
          : null,
    );
  }

  @override
  Future<void> tapElement(int element, {bool isLong = false}) =>
      _act('screen.tapElement', {'element': element, 'isLong': isLong});

  @override
  Future<void> tap(int x, int y, {bool isLong = false}) =>
      _act('screen.tap', {'x': x, 'y': y, 'isLong': isLong});

  @override
  Future<void> swipe({
    required int fromX,
    required int fromY,
    required int toX,
    required int toY,
    Duration duration = const Duration(milliseconds: 300),
  }) => _act('screen.swipe', {
    'fromX': fromX,
    'fromY': fromY,
    'toX': toX,
    'toY': toY,
    'duration': duration,
  });

  @override
  Future<void> type(int element, String text) =>
      _act('screen.type', {'element': element, 'text': text});

  @override
  Future<void> press(ScreenKey key) => _act('screen.press', {'key': key});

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
