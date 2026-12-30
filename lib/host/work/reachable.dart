import 'dart:async';

import 'package:fc_native/fc_native.dart'
    show
        NativeErrorCode,
        NativeException,
        NativeServiceNotice,
        NativeServiceStop,
        NativeServiceTriggers,
        NativeServiceUpkeep,
        NativeSystem;
import 'package:logging/logging.dart';

import '../../app/state/preferences.dart' show Preference;

final Logger _log = Logger('host.service');

/// When the agents of this phone can be reached. The user decides, see
/// docs/architecture/energy.md.
enum Availability {
  /// While the app is open, and until the work that was started is done.
  whenOpen,

  /// Always, with a permanent notification on Android and a Live Activity on
  /// iOS.
  always,

  /// As long as the phone charges.
  whileCharging,
}

/// The foreground service of Android, without which the system stops an app
/// that is not on the screen within a minute, whatever leases it holds.
///
/// It runs for one of three reasons: the user wants to be reachable, an agent
/// was still working when the user left the app, or the user and an agent talk.
/// In the last two cases it goes away together with the work or the talk.
///
/// An iPhone has a silent sound in its place, which knows only the first reason:
/// work and calls have ways of their own there. When a telephone call takes the
/// sound, the native half goes on by itself after it and wakes us.
final class ReachableService {
  ReachableService(
    this._system, {
    required this._isAndroid,
    required this._notice,
    required this._isForeground,
    required this._isCharging,
    required this._isBusy,
    required this._stopWork,
    required this._hasRefused,
    this._onRunning = _ignore,
    this._onRefused = _nothing,
  });

  static void _ignore({required bool isRunning}) {}
  static void _nothing() {}

  /// The next piece of work often begins right after the last one, and from the
  /// background Android would not let the service start again.
  static const Duration linger = Duration(seconds: 5);

  final NativeSystem _system;
  final bool _isAndroid;

  /// The words of the notification. [isWorking] is true when the service is
  /// only there for work.
  final NativeServiceNotice Function({
    required bool isWorking,
    required bool usesMicrophone,
  })
  _notice;
  final bool Function() _isForeground;
  final bool Function() _isCharging;
  final bool Function() _isBusy;
  final void Function() _stopWork;

  /// Without the service the system may freeze the app at any moment.
  final void Function({required bool isRunning}) _onRunning;

  /// The user wants to be reachable, and the system does not allow it now. Told
  /// once until it runs again or the app was opened.
  final void Function() _onRefused;

  /// Whether it was told. Outlives the process, because every routine starts
  /// another one, and each finds the same.
  final Preference<bool> _hasRefused;

  /// Null until the settings are known. Whatever the system started before that
  /// is left alone.
  Availability? _mode;

  /// Null while it is not known, because the service can start without us.
  bool? _isRunning;
  bool? _runsForWork;
  bool _isTalking = false;
  bool _hasMicrophone = false;

  /// They pressed *Stop*. Nothing starts it before they open the app again.
  bool _waitsForUser = false;

  /// The system has ended the service or does not let it start now. Whatever wakes
  /// the phone next is a new chance.
  bool _waitsForWake = false;

  /// The system has ended it, and an iPhone would take it up again by itself.
  bool _mayComeBack = false;
  bool _isSettling = false;
  bool _isDirty = false;
  bool _isClosed = false;
  Timer? _lingering;

  Availability? get mode => _mode;
  set mode(Availability? value) {
    if (value == _mode || value == null) return;
    // It can also change without the user, such as when an agent gets its first
    // messenger from another device. That does not undo a *Stop*.
    if (_isForeground() && _mode != null) _waitsForUser = false;
    if (_mode != null) _waitsForWake = false;
    _mode = value;
    unawaited(_setTriggers(value));
    review();
  }

  Future<void> _setTriggers(Availability mode) => _trying(
    () => _system.setServiceTriggers(
      NativeServiceTriggers(
        onBoot: mode == Availability.always,
        whileCharging: mode == Availability.whileCharging,
      ),
    ),
  );

  /// How the service keeps the phone reachable while it runs. The system also
  /// starts it without us, so the native side remembers it.
  set upkeep(NativeServiceUpkeep value) {
    final before = _upkeep;
    if (!_isAndroid ||
        value.hold == before?.hold &&
            value.pulseMinutes == before?.pulseMinutes) {
      return;
    }
    _upkeep = value;
    unawaited(_trying(() => _system.setServiceUpkeep(value)));
  }

  NativeServiceUpkeep? _upkeep;

  bool get _isWished => switch (_mode) {
    Availability.always => true,
    Availability.whileCharging => _isCharging(),
    Availability.whenOpen || null => false,
  };

  bool get _isForWork =>
      _isAndroid &&
      !_isForeground() &&
      (_isBusy() || (_lingering?.isActive ?? false));

  /// Whether the service runs, as far as that is known.
  bool? get isRunning => _isRunning;

  /// A process that was started by the service finds it running. Another one
  /// may begin for an alarm after the user has pressed *Stop*.
  void found({required bool isRunning, bool wasStoppedByUser = false}) {
    if (_isRunning != null) return;
    _waitsForUser = wasStoppedByUser && !_isForeground();
    _setRunning(isRunning);
    if (_hasNewWords) wordsChanged();
  }

  void _setRunning(bool value) {
    if (!value) _hasMicrophone = false;
    // Whoever listens takes it as not running until told otherwise.
    final isNews = value != (_isRunning ?? false);
    _isRunning = value;
    if (isNews) _onRunning(isRunning: value);
  }

  /// The user and an agent talk. Android lets an app use the microphone after
  /// the user has left it only if the service began to do so before.
  set isTalking(bool value) {
    if (value == _isTalking || !_isAndroid) return;
    _isTalking = value;
    review();
  }

  /// The user wants it back after a *Stop*, without leaving the app first.
  void start() {
    _waitsForUser = false;
    _waitsForWake = false;
    _hasRefused.value = false;
    review();
  }

  /// The user came or went.
  void foregroundChanged() {
    if (_isForeground()) {
      _waitsForUser = false;
      _waitsForWake = false;
      _hasRefused.value = false;
    }
    review();
  }

  /// The phone woke up, for an alarm or a look at the connections.
  void woken() {
    if (!_waitsForWake) return;
    _waitsForWake = false;
    review();
  }

  /// The phone was plugged in or not any more. That is a new chance for the
  /// service, but does not undo a *Stop*.
  void chargingChanged() {
    if (_mode == Availability.whileCharging && _isCharging()) {
      _waitsForWake = false;
    }
    review();
  }

  /// Work began or ended.
  void busyChanged() {
    _lingering?.cancel();
    _lingering = !_isBusy() && (_runsForWork ?? false) && !_isForeground()
        ? Timer(linger, review)
        : null;
    review();
  }

  /// The words changed before it was known whether anybody shows them.
  bool _hasNewWords = false;

  /// The language or the words changed.
  void wordsChanged() {
    _hasNewWords = _isRunning == null;
    if (_isRunning ?? false) {
      unawaited(
        _trying(
          () => _system.updateService(
            _notice(
              isWorking: _runsForWork ?? false,
              usesMicrophone: _hasMicrophone,
            ),
          ),
        ),
      );
    }
  }

  void stopped(NativeServiceStop by) {
    if (by == NativeServiceStop.app) {
      // We did it, and may have started it again since then.
      return;
    }
    _setRunning(false);
    if (by == NativeServiceStop.user) {
      _waitsForUser = true;
      // *Stop* means everything, not only the notification.
      _stopWork();
    } else {
      _waitsForWake = true;
      _mayComeBack = !_isAndroid;
    }
  }

  /// Compares what should be with what is.
  void review() {
    if (_isClosed) return;
    _isDirty = true;
    if (!_isSettling) unawaited(_settle());
  }

  Future<void> _settle() async {
    _isSettling = true;
    while (_isDirty) {
      _isDirty = false;
      await _trying(_step);
    }
    _isSettling = false;
  }

  Future<void> _step() async {
    final isWished = !_isClosed && _isWished;
    final isWanted =
        !_waitsForUser &&
        !_waitsForWake &&
        (isWished || !_isClosed && (_isForWork || _isTalking));
    if (!isWanted) {
      // Before the settings are known, only what we started ourselves.
      if (_mode == null && _runsForWork != true) return;
      if (_isRunning == false && (isWished || !_mayComeBack)) return;
      _mayComeBack = false;
      await _system.stopService();
      _setRunning(false);
      _runsForWork = null;
      return;
    }
    final isWorking = !isWished;
    // It can only begin while the app is on the screen, and goes on after that.
    final usesMicrophone = _isTalking && (_hasMicrophone || _isForeground());
    if (!isWorking && _runsForWork == null && (_isRunning ?? false)) {
      // The system has started it, with the last words that stay true. Whatever
      // we know better comes with [wordsChanged].
      _runsForWork = false;
    }
    if ((_isRunning ?? false) &&
        isWorking == _runsForWork &&
        usesMicrophone == _hasMicrophone) {
      return;
    }
    try {
      // Starting one that runs only changes its words and its type.
      await _start(isWorking: isWorking, usesMicrophone: usesMicrophone);
      _runsForWork = isWorking;
      _mayComeBack = false;
      _hasRefused.value = false;
      _setRunning(true);
    } on NativeException catch (error) {
      if (error.code != NativeErrorCode.background) rethrow;
      // The work goes on for as long as Android lets it.
      _log.info('The service cannot start from the background');
      _waitsForWake = true;
      _mayComeBack = !_isAndroid;
      if (isWished && _isRunning != true && !_hasRefused.value) {
        _hasRefused.value = true;
        _onRefused();
      }
      // One that runs is not refused.
      _setRunning(false);
    }
  }

  Future<void> _start({
    required bool isWorking,
    required bool usesMicrophone,
  }) async {
    try {
      await _system.startService(
        _notice(isWorking: isWorking, usesMicrophone: usesMicrophone),
      );
      _hasMicrophone = usesMicrophone;
    } on NativeException catch (error) {
      if (!usesMicrophone) rethrow;
      // Without the permission, or too late. Everything else goes on.
      _log.info('The service has no microphone: ${error.code.name}');
      await _system.startService(
        _notice(isWorking: isWorking, usesMicrophone: false),
      );
      _hasMicrophone = false;
    }
  }

  static Future<void> _trying(Future<void> Function() call) async {
    try {
      await call();
    } on NativeException catch (error) {
      _log.warning('The service did not follow: $error');
    }
  }

  /// Leaves a service the user wishes alone: the next start of the app finds it.
  void close() {
    _isClosed = true;
    _lingering?.cancel();
    if (_isAndroid && (_runsForWork ?? false)) {
      unawaited(_trying(_system.stopService));
    }
  }
}
