import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

import '../../app/services/speech.dart';

final Logger _log = Logger('app.talk');

/// Hears one thing after the other that the user says. Keeps what was
/// interrupted, so that nobody has to begin again.
final class Hearer {
  Hearer(
    this._speech, {
    required this.onChange,
    required this.onSaid,
    required this.onSilence,
    required this.onObstacle,
    this._timers = Timer.new,
  });

  final Speech _speech;
  final Timer Function(Duration, void Function()) _timers;

  /// There is more [text], or the microphone is on.
  final void Function() onChange;

  /// The user has finished.
  final void Function(String text) onSaid;

  /// Nobody has said anything for as long as was given to [start].
  final void Function() onSilence;
  final void Function(SpeechObstacle obstacle) onObstacle;

  /// So long a pause means that the user has finished.
  static const Duration pause = Duration(milliseconds: 1500);

  /// After so long without a word nobody seems to be there.
  static const Duration patience = Duration(seconds: 30);

  /// Some recognizers give up after a few seconds without a word. They are
  /// started again this often.
  static const int _mostRestarts = 8;

  String _kept = '';
  String _heard = '';
  int _run = 0;
  Listening? _listening;
  StreamSubscription<String>? _changes;
  Timer? _timer;

  /// Between [start] and the first of the calls it leads to.
  bool get isOn => _isOn;
  bool _isOn = false;

  /// Whether the microphone was on at least once, and the talk has begun.
  bool get hasBegun => _hasBegun;
  bool _hasBegun = false;

  /// Everything since [onSaid].
  String get text => [_kept, _heard].where((part) => part.isNotEmpty).join(' ');

  ValueListenable<double>? get level => _listening?.level;

  Future<void> start([Duration patience = patience]) async {
    stop();
    final run = _run;
    _isOn = true;
    for (var restarts = 0; restarts <= _mostRestarts; restarts++) {
      final Listening listening;
      try {
        listening = await _speech.listen(
          endsAfterPause: pause,
          opensCall: !_hasBegun,
        );
      } on SpeechUnavailable catch (error) {
        if (run != _run) return;
        stop();
        return onObstacle(error.obstacle);
      } on Object catch (error, stack) {
        // Whatever it was, the user has to be able to try again.
        _log.warning('The microphone did not come on', error, stack);
        if (run != _run) return;
        stop();
        return onObstacle(SpeechObstacle.busy);
      }
      _hasBegun = true;
      if (run != _run) return listening.cancel();
      _listening = listening;
      _changes = listening.text.changes.listen(_onText);
      // Not earlier: the system may have asked for permission until now.
      if (_timer == null) wait(patience);
      onChange();
      final heard = await listening.done;
      if (run != _run) return;
      unawaited(_changes?.cancel());
      _heard = heard.trim();
      if (text.isNotEmpty) {
        stop();
        final said = text;
        forget();
        return onSaid(said);
      }
      if (listening.obstacle case final obstacle?) {
        stop();
        return onObstacle(obstacle);
      }
    }
    stop();
    onSilence();
  }

  void _onText(String text) {
    _heard = text.trim();
    wait(patience);
    onChange();
  }

  /// Gives the user so long from now on.
  void wait(Duration patience) {
    _timer?.cancel();
    _timer = _timers(patience, () {
      if (text.isNotEmpty) return finish();
      stop();
      onSilence();
    });
  }

  /// Takes what was said as finished.
  void finish() => unawaited(_listening?.finish());

  /// Turns the microphone off. Nothing is called any more, and [text] stays.
  void stop() {
    _run++;
    _isOn = false;
    _kept = text;
    _heard = '';
    _timer?.cancel();
    _timer = null;
    unawaited(_changes?.cancel());
    _changes = null;
    unawaited(_listening?.cancel());
    _listening = null;
  }

  void forget() => _kept = _heard = '';
}
