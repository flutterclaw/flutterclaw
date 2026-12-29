import 'dart:async';
import 'dart:typed_data';

import 'package:fc_native/fc_native.dart' as native;
import 'package:fc_native/fc_native.dart' show NativeErrorCode, NativeException;
import 'package:fc_phone/fc_phone.dart';

import '../camera/temp_files.dart';
import '../outside/handed_files.dart';
import '../permissions/guard.dart';
import 'jpeg_size.dart';
import 'screen_elements.dart';

/// Other apps in the hands of an agent, through the accessibility service.
///
/// The native half shows who is at it and a way to stop it, refuses while the
/// phone is locked, and keeps away from apps that protect the user.
final class PhoneScreenControl implements ScreenControl {
  PhoneScreenControl(
    this._screen, {
    required this._files,
    required this._labels,
  });

  static const int _pictureSide = 1600;
  static const Duration _longPress = Duration(milliseconds: 700);

  final native.NativeScreen _screen;
  final TemporaryFiles _files;

  /// What the bar says, in the language of the user.
  final native.ScreenBarLabels Function() _labels;

  StreamSubscription<native.ScreenEvent>? _events;
  void Function(ScreenStop why)? _onStopped;

  /// Runs while the sign of the last one goes away.
  Future<void>? _ending;

  /// What the agent saw last, and how much of it was asked for.
  native.ScreenSnapshot? _seen;
  int _most = 200;

  @override
  Future<void> begin({
    required String agent,
    required void Function(ScreenStop why) onStopped,
  }) async {
    if (_onStopped != null) {
      throw const PhoneUnavailable(
        Obstacle.busy,
        'Another agent is using the screen right now.',
      );
    }
    _onStopped = onStopped;
    _seen = null;
    try {
      // Or it would take away the new sign.
      await _ending;
      await _requireAccess();
      _events = _screen.events.listen(_hear);
      await _guarded(
        () => _screen.showControlBar(
          agentName: agent,
          step: '',
          labels: _labels(),
        ),
      );
    } on Object {
      if (identical(_onStopped, onStopped)) await _close();
      rethrow;
    }
    // The user was faster than the answer.
    if (!identical(_onStopped, onStopped)) throw _stopped;
  }

  Future<void> _requireAccess() async {
    switch (await _guarded(_screen.access)) {
      case native.ScreenAccess.on:
        return;
      case native.ScreenAccess.unsupported:
        throw const PhoneUnavailable(
          Obstacle.unsupported,
          'This edition of FlutterClaw cannot control the screen.',
        );
      case native.ScreenAccess.off:
        throw const PhoneUnavailable(
          Obstacle.switchedOff,
          'Screen control is off. The user can switch FlutterClaw on in the '
          'settings of the phone, under Accessibility.',
        );
      case native.ScreenAccess.restricted:
        throw const PhoneUnavailable(
          Obstacle.notAllowed,
          'Android does not let the user switch screen control on yet. In the '
          'settings of the phone, on the page of the app FlutterClaw, they '
          'have to choose "Allow restricted settings" in the menu first.',
        );
      case native.ScreenAccess.blocked:
        throw const PhoneUnavailable(
          Obstacle.notAllowed,
          'Advanced Protection of the phone does not allow screen control.',
        );
    }
  }

  void _hear(native.ScreenEvent event) {
    switch (event) {
      case native.ScreenControlEnded(:final reason):
        _end(reason == 'lock' ? ScreenStop.lock : ScreenStop.user);
      case native.ScreenAccessChanged(:final access):
        if (access != native.ScreenAccess.on) _end(ScreenStop.access);
      // Whoever has asked listens for it.
      case native.ScreenQuestionAnswered():
        break;
    }
  }

  /// It ended without the agent.
  void _end(ScreenStop why) {
    final onStopped = _onStopped;
    unawaited(_close());
    onStopped?.call(why);
  }

  Future<void> _close() async {
    _onStopped = null;
    _seen = null;
    final events = _events;
    _events = null;
    await events?.cancel();
  }

  @override
  Future<bool> awaitTurn() => _act(_screen.awaitTurn);

  @override
  Future<void> waitForUser({required bool isWaiting}) =>
      _act(() => _screen.waitForUser(isWaiting: isWaiting));

  @override
  Future<void> show(String step) => _act(() => _screen.updateControlBar(step));

  @override
  Future<void> end() async {
    final gone = Completer<void>();
    _ending = gone.future;
    try {
      await _close();
      await _guarded(_screen.hideControlBar);
    } finally {
      gone.complete();
      if (_ending == gone.future) _ending = null;
    }
  }

  @override
  Future<ScreenView> look({int maxElements = 200, bool withPicture = false}) =>
      _act(() async {
        final view = await _screen.snapshot(maxElements: maxElements);
        _seen = view;
        _most = maxElements;
        return ScreenView(
          appId: view.packageName,
          app: view.appName,
          width: view.width,
          height: view.height,
          elements: inReadingOrder(view.elements),
          wasCut: view.wasTruncated,
          picture: withPicture ? await _picture() : null,
        );
      });

  Future<PhoneFile?> _picture() async {
    final Uint8List bytes;
    try {
      bytes = await _screen.screenshot(maxSide: _pictureSide);
    } on NativeException catch (error) {
      switch (error.code) {
        // The app forbids it, or the system took none.
        case NativeErrorCode.protected || NativeErrorCode.failed:
          return null;
        default:
          rethrow;
      }
    }
    final size = jpegSize(bytes);
    return PhoneFile(
      path: await _files.write(bytes, 'screen.jpg'),
      mimeType: 'image/jpeg',
      width: size?.width,
      height: size?.height,
    );
  }

  @override
  Future<void> tapElement(int element, {bool isLong = false}) => _act(() async {
    final now = await _find(element);
    final app = _seenApp;
    if (!isLong) return _screen.tapElement(now.id, expectedPackage: app);
    await _screen.tap(
      (now.left + now.right) ~/ 2,
      (now.top + now.bottom) ~/ 2,
      expectedPackage: app,
      hold: _longPress,
    );
  });

  @override
  Future<void> tap(int x, int y, {bool isLong = false}) => _act(
    () => _screen.tap(
      x,
      y,
      expectedPackage: _seenApp,
      hold: isLong ? _longPress : Duration.zero,
    ),
  );

  @override
  Future<void> swipe({
    required int fromX,
    required int fromY,
    required int toX,
    required int toY,
    Duration duration = const Duration(milliseconds: 300),
  }) => _act(
    () => _screen.swipe(
      fromX: fromX,
      fromY: fromY,
      toX: toX,
      toY: toY,
      expectedPackage: _seenApp,
      duration: duration,
    ),
  );

  @override
  Future<void> type(int element, String text) => _act(() async {
    final now = await _find(element);
    await _screen.setText(now.id, text, expectedPackage: _seenApp);
  });

  @override
  Future<void> press(ScreenKey key) => _act(
    () => _screen.press(
      native.ScreenKey.values.byName(key.name),
      // The others lead away from wherever the user is.
      expectedPackage: key == ScreenKey.enter ? _seenApp : null,
    ),
  );

  native.ScreenSnapshot get _look =>
      _seen ??
      (throw const PhoneFailed('Look at the screen before touching it.'));

  /// The native half touches nothing when another app has come to the front
  /// since the agent looked, such as the question for a permission.
  String get _seenApp => _look.packageName;

  /// Looks again, because the numbers change with every look.
  Future<native.ScreenElement> _find(int id) async {
    final then = _look;
    final now = await _screen.snapshot(maxElements: _most);
    if (now.packageName != then.packageName) throw _elsewhere;
    final element = then.elements.where((element) => element.id == id);
    if (element.isEmpty) throw const PhoneFailed('There is no such element.');
    return sameElement(element.first, now.elements) ??
        (throw const PhoneFailed(
          'That is not on the screen any more. Nothing was touched. Look at '
          'the screen again.',
        ));
  }

  /// Runs [call] while the agent has the screen.
  Future<T> _act<T>(Future<T> Function() call) async {
    final before = _onStopped;
    if (before == null) throw _stopped;
    final T result;
    try {
      result = await _guarded(call);
    } on PhoneUnavailable catch (error) {
      // The answer can be faster than the event.
      if (error.obstacle == Obstacle.dismissed &&
          identical(_onStopped, before)) {
        _end(ScreenStop.user);
      }
      rethrow;
    }
    if (!identical(_onStopped, before)) throw _stopped;
    return result;
  }

  static Future<T> _guarded<T>(Future<T> Function() call) =>
      guard('control the screen', () async {
        try {
          return await call();
        } on NativeException catch (error) {
          throw switch (error.code) {
            NativeErrorCode.locked => const PhoneUnavailable(
              Obstacle.needsScreen,
              'The phone is locked. Nothing can be done on it until the user '
              'unlocks it.',
            ),
            NativeErrorCode.protected => const PhoneFailed(
              'Agents cannot see or touch this app or this field. When the '
              'user has just answered in FlutterClaw, it is in front now: open '
              'your app again.',
            ),
            NativeErrorCode.stopped => _stopped,
            NativeErrorCode.notFound => _elsewhere,
            _ => error,
          };
        }
      });

  static const PhoneFailed _elsewhere = PhoneFailed(
    'The screen has changed: another app or a question of the system is in '
    'front, or the element is gone. Nothing was touched. Look at the screen '
    'again.',
  );

  static const PhoneUnavailable _stopped = PhoneUnavailable(
    Obstacle.dismissed,
    'The user has stopped it, or the screen went off.',
  );
}
