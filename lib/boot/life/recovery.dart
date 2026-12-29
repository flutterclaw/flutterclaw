import 'dart:async';
import 'dart:math';

import 'package:fc_client/fc_client.dart' show Live;
import 'package:fc_core/fc_core.dart' show Clock;
import 'package:logging/logging.dart';

import '../../app/state/preferences.dart' show Preference;
import '../../local/this_phone.dart' show PhoneBroken, PhoneReady, PhoneState;
import '../errors/start_guard.dart';

final Logger _log = Logger('app.recovery');

/// Brings agents back that could not start or have ended, also when nobody
/// looks at the phone, and tells the user once that they are gone.
///
/// A phone that answers others for weeks has nobody who would press a button.
/// What is wrong often goes away: the memory was short, the disk full, or the
/// phone locked. Each try comes later than the one before, so that what stays
/// broken costs nothing.
final class Recovery {
  Recovery({
    required this._state,
    required this._isVisible,
    required this._guard,
    required this._clock,
    required this._isAndroid,
    required this._isTold,
    required this._restart,
    required this._tell,
  });

  /// Before each try. The last one is repeated.
  static const List<Duration> pauses = [
    Duration(minutes: 1),
    Duration(minutes: 5),
    Duration(minutes: 15),
    Duration(hours: 1),
  ];

  /// Agents that have worked this long are not the ones from before any more.
  static const Duration proof = Duration(minutes: 10);

  final Live<PhoneState> _state;
  final Live<bool> _isVisible;
  final StartGuard _guard;
  final Clock _clock;

  final bool _isAndroid;

  /// Outlives the process, which may start many times while they are gone.
  final Preference<bool> _isTold;
  final Future<void> Function() _restart;
  final void Function() _tell;

  final List<StreamSubscription<Object?>> _listening = [];
  int _tries = 0;

  /// The next try, by [Clock.elapsed]. Null while none is to come.
  Duration? _due;
  Timer? _timer;
  Timer? _proving;
  bool _isClosed = false;

  /// iOS starts the app now and then with nobody looking, also while the phone
  /// is locked and nothing can be read. That is no reason to tell the user.
  late bool _isMissed = _isAndroid;

  void start() {
    _listening
      ..add(_state.changes.listen((_) => _review()))
      ..add(
        _isVisible.changes.listen((isVisible) {
          if (!isVisible) _left();
        }),
      );
    _review();
  }

  void _review() {
    switch (_state.value) {
      case PhoneReady():
        _isMissed = true;
        _cancel();
        if (_tries > 0 || _isTold.value) {
          _proving ??= Timer(proof, _forget);
        }
      case PhoneBroken() when _due == null:
        _proving?.cancel();
        _proving = null;
        _say();
        // On an iPhone that is not held no time passes until it is opened.
        _plan();
      default:
        break;
    }
  }

  void _forget() {
    _proving = null;
    _tries = 0;
    _isTold.value = false;
  }

  /// Nothing covers what the user does. They hear of it when they have left.
  void _say() {
    if (_isTold.value || !_isMissed || _isVisible.value) return;
    _isTold.value = true;
    _tell();
  }

  void _plan() {
    final pause = _guard.isPaused
        ? _guard.remaining
        : pauses[min(_tries, pauses.length - 1)];
    _tries++;
    _log.info('The agents get another chance in ${pause.inMinutes} min');
    _due = _clock.elapsed() + pause;
    // Never at once: the start that has just failed is not quite over.
    _timer = Timer(pause, look);
  }

  void _left() {
    if (_state.value is! PhoneBroken) return;
    _say();
    look();
  }

  /// Tries again if it is time. Call it when the phone wakes up, because no
  /// timer advances while it sleeps.
  void look() {
    final due = _due;
    if (due == null || _isClosed) return;
    _timer?.cancel();
    final left = due - _clock.elapsed();
    if (left > Duration.zero) {
      _timer = Timer(left, look);
      return;
    }
    // The user is asked whether to start what ends the app.
    if (_guard.isPaused && _isVisible.value) return;
    _cancel();
    unawaited(_restart());
  }

  void _cancel() {
    _due = null;
    _timer?.cancel();
    _timer = null;
  }

  Future<void> close() async {
    _isClosed = true;
    _cancel();
    _proving?.cancel();
    for (final subscription in _listening) {
      await subscription.cancel();
    }
  }
}
