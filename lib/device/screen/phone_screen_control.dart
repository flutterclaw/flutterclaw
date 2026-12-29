import 'dart:async';

import 'package:fc_native/fc_native.dart' as native;
import 'package:fc_native/fc_native.dart' show NativeErrorCode, NativeException;
import 'package:fc_phone/fc_phone.dart';

import '../camera/temp_files.dart';
import '../everyday/apps.dart' show careIn;
import '../outside/handed_files.dart';
import '../permissions/guard.dart';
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
    this._mayWake = _never,
  });

  final native.NativeScreen _screen;
  final TemporaryFiles _files;

  /// What the bar says, in the language of the user.
  final native.ScreenBarLabels Function() _labels;

  /// Whether a phone that sleeps may be woken for it.
  final bool Function() _mayWake;

  static bool _never() => false;

  StreamSubscription<native.ScreenEvent>? _events;
  void Function(ScreenStop why)? _onStopped;

  /// Runs while the sign of the last one goes away.
  Future<void>? _ending;

  /// The app that was in front when the agent looked last.
  String? _seen;

  @override
  Future<void> checkUnlocked() =>
      _guarded(() => _screen.checkUnlocked(mayWake: _mayWake()));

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
          mayWake: _mayWake(),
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
          'This phone cannot control the screen.',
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
  Future<void> allow(Set<String> appIds) =>
      _act(() => _screen.allowApps(appIds));

  @override
  Future<ScreenView> look({int maxElements = 400, bool isSettled = false}) =>
      _act(() async {
        final view = await _screen.snapshot(
          maxElements: maxElements,
          isSettled: isSettled,
        );
        _seen = view.packageName;
        return ScreenView(
          appId: view.packageName,
          app: view.appName,
          width: view.width,
          height: view.height,
          elements: elementsOf(view),
          wasCut: view.wasTruncated,
          isAllowed: view.isAllowed,
          window: view.windowId,
          isDialog: view.isDialog,
          isKeyboardOpen: view.isKeyboardOpen,
          windowApps: [
            for (final it in view.windowApps)
              (id: it.packageName, name: it.name),
          ],
          cares: {
            view.packageName: ?careIn(view.care),
            for (final it in view.windowApps) it.packageName: ?careIn(it.care),
          },
        );
      });

  @override
  Future<bool> awaitChange(Duration most) =>
      _act(() => _screen.awaitChange(most));

  @override
  Future<ScreenShot?> picture({List<ScreenMark> marks = const []}) =>
      _act(() async {
        final native.ScreenShot shot;
        try {
          shot = await _screen.screenshot(marks: marks.map(_mark).toList());
        } on NativeException catch (error) {
          switch (error.code) {
            // The app forbids it, or the system took none.
            case NativeErrorCode.protected || NativeErrorCode.failed:
              return null;
            default:
              rethrow;
          }
        }
        return ScreenShot(
          PhoneFile(
            path: await _files.write(shot.jpeg, 'screen.jpg'),
            mimeType: 'image/jpeg',
            width: shot.width,
            height: shot.height,
          ),
          isSame: shot.isSame,
        );
      });

  static native.ScreenMark _mark(ScreenMark mark) {
    final ScreenElement(:left, :top, :width, :height) = mark.element;
    return native.ScreenMark(
      number: mark.number,
      left: left,
      top: top,
      right: left + width,
      bottom: top + height,
    );
  }

  @override
  Future<void> tapElement(int element, {bool isLong = false}) => _act(
    () => _screen.tapElement(element, expectedPackage: _app, isLong: isLong),
  );

  @override
  Future<void> touch(List<ScreenFinger> fingers) => _act(
    () => _screen.touch([
      for (final it in fingers)
        native.ScreenFinger(
          fromX: it.fromX,
          fromY: it.fromY,
          toX: it.toX,
          toY: it.toY,
          startMillis: it.start.inMilliseconds,
          holdMillis: it.hold.inMilliseconds,
          millis: it.duration.inMilliseconds,
        ),
    ], expectedPackage: _app),
  );

  @override
  Future<bool> type(
    int element,
    String text, {
    bool isAdded = false,
    bool isSecret = false,
  }) => _act(
    () => _screen.setText(
      element,
      text,
      expectedPackage: _app,
      isAdded: isAdded,
      isSecret: isSecret,
    ),
  );

  @override
  Future<ScreenScroll> scroll(ScreenDirection direction, {int? element}) =>
      _act(() async {
        final done = await _screen.scroll(
          native.ScreenDirection.values.byName(direction.name),
          expectedPackage: _app,
          id: element,
        );
        return ScreenScroll.values.byName(done.name);
      });

  @override
  Future<void> press(ScreenKey key) => _act(
    () => _screen.press(
      native.ScreenKey.values.byName(key.name),
      // Some lead away from wherever the user is.
      expectedPackage: _seen,
    ),
  );

  @override
  Future<void> openLink(String appId, Uri link) =>
      _act(() => _screen.openLink(appId, '$link'));

  /// The native half touches nothing when another app has come to the front
  /// since the agent looked, such as the question for a permission.
  String get _app =>
      _seen ??
      (throw const PhoneFailed('Look at the screen before touching it.'));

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

  Future<T> _guarded<T>(
    Future<T> Function() call,
  ) => guard('control the screen', () async {
    try {
      return await call();
    } on NativeException catch (error) {
      throw switch (error.code) {
        NativeErrorCode.locked => const PhoneUnavailable(
          Obstacle.needsScreen,
          'The phone is locked. Nothing can be done in other apps until the '
          'user unlocks it. Tell them so. While nobody is there it works only '
          'on a phone that answers all the time and has no lock, or one that '
          'is only a swipe, with "Wake the screen" on the page "Use other '
          'apps" of FlutterClaw.',
        ),
        NativeErrorCode.protected => const PhoneFailed(
          'Agents cannot see or touch this: FlutterClaw and pages where its '
          'rights are, the lock of the phone, or a password that is not typed '
          'with type_secret. When the user has just answered in FlutterClaw, '
          'it is in front now: open your app again.',
        ),
        NativeErrorCode.stopped => _stopped,
        // Off for the native half also means that Android does not connect it.
        NativeErrorCode.off
            when await _screen.access() == native.ScreenAccess.on =>
          _notConnected,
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

  static const PhoneUnavailable _notConnected = PhoneUnavailable(
    Obstacle.switchedOff,
    'Screen control is on, but Android has not started it. Try again in a '
    'minute. If that does not help, the user has to switch FlutterClaw off '
    'and on again in the settings of the phone, under Accessibility.',
  );

  static const PhoneUnavailable _stopped = PhoneUnavailable(
    Obstacle.dismissed,
    'The user has stopped it, or the screen went off.',
  );
}
