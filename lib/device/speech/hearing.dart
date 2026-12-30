import 'dart:async';
import 'dart:math';

import 'package:fc_client/fc_client.dart' show LiveValue;
import 'package:fc_core/fc_core.dart';
import 'package:flutter/foundation.dart';

import '../../app/services/speech.dart';
import 'recognizer.dart';

/// One time the user speaks. The recognizer of the system hears it in
/// stretches; where nobody asked for an end they are put together.
final class Hearing implements Listening {
  Hearing(
    this._recognizer, {
    required this._language,
    required this._isInCall,
    this._endsAfterPause,
    this._onCall,
    this._timers = Timer.new,
    this._clock = const SystemClock(),
  });

  final Recognizer _recognizer;
  final String _language;
  final Duration? _endsAfterPause;
  final Future<bool> Function() _isInCall;

  /// A call has ended it. Runs before [done] completes.
  final void Function()? _onCall;
  final Timer Function(Duration, void Function()) _timers;
  final Clock _clock;

  /// The last words need a moment after the microphone is off.
  static const Duration _lastWords = Duration(milliseconds: 2500);

  /// Some recognizers say that it has ended before they give their only words.
  static const Duration _afterword = Duration(milliseconds: 700);

  static const Duration _rest = Duration(milliseconds: 300);
  static const Duration _levelStep = Duration(milliseconds: 90);

  /// After so many stretches without a word nobody seems to be there.
  static const int _mostEmpty = 12;
  static const int _mostRetries = 3;

  final LiveValue<String> _text = LiveValue('');
  final ValueNotifier<double> _level = ValueNotifier(0);
  final Completer<String> _done = Completer();
  final Completer<void> _released = Completer();

  _Stretch? _stretch;
  Future<bool>? _starting;
  String _kept = '';
  bool _isFinishing = false;
  int _empty = 0;
  int _retries = 0;
  Timer? _pause;
  Timer? _deadline;
  Timer? _restart;
  double _loudest = 0;
  Duration _levelAt = Duration.zero;
  StretchFault? _fault;

  /// Completes when the microphone is off and may be used by others.
  Future<void> get released => _released.future;

  @override
  SpeechObstacle? get obstacle => _fault?.obstacle;

  @override
  LiveValue<String> get text => _text;
  @override
  ValueListenable<double> get level => _level;
  @override
  Future<String> get done => _done.future;

  /// Turns the microphone on. False when that did not work, and then
  /// [obstacle] says why.
  Future<bool> begin() async {
    final hasBegun = await _listen();
    return hasBegun || _fault?.obstacle == null;
  }

  @override
  Future<void> finish() async {
    if (_done.isCompleted) return;
    if (!_isFinishing) {
      _isFinishing = true;
      _pause?.cancel();
      _restart?.cancel();
      if (_stretch == null) {
        _complete();
      } else {
        _deadline = _timers(_lastWords, _complete);
        unawaited(_recognizer.stop());
      }
    }
    await _done.future;
  }

  @override
  Future<void> cancel() async {
    if (!_done.isCompleted) {
      _kept = '';
      _stretch?.words = '';
      _complete();
    }
    await _released.future;
  }

  /// Something else needs the microphone. What was said until now stays.
  void interrupt() => _complete();

  Future<bool> _listen() async {
    final stretch = _Stretch(this, _clock.elapsed());
    _stretch = stretch;
    final hasBegun = await (_starting = _recognizer.start(
      stretch,
      language: _language,
    ));
    if (_done.isCompleted) return true;
    // Stopping did nothing before it had begun.
    if (hasBegun && _isFinishing) unawaited(_recognizer.stop());
    return hasBegun;
  }

  void _onWords(_Stretch stretch, String words, {required bool isFinal}) {
    if (stretch != _stretch) return;
    final isNew = words.trim() != stretch.words;
    // A last result can be empty although there were words before.
    if (words.trim().isNotEmpty) stretch.words = words.trim();
    if (isNew) {
      _text.value = _all;
      final pause = _endsAfterPause;
      if (pause != null && !_isFinishing && stretch.words.isNotEmpty) {
        _pause?.cancel();
        _pause = _timers(pause, () => unawaited(finish()));
      }
    }
    // Android turns the microphone off a second later, for no use.
    if (isFinal || stretch.hasEnded) unawaited(_end(stretch, null));
  }

  void _onLevel(_Stretch stretch, double level) {
    if (stretch != _stretch) return;
    _loudest = max(_loudest, level);
    final now = _clock.elapsed();
    if (now - _levelAt < _levelStep) return;
    _levelAt = now;
    _level.value = _loudest;
    _loudest = 0;
  }

  void _onEnd(_Stretch stretch, StretchFault? fault) {
    if (stretch != _stretch) return;
    if (_isFinishing && _all.isEmpty && fault == null && !stretch.hasEnded) {
      stretch.hasEnded = true;
      _deadline?.cancel();
      _deadline = _timers(_afterword, _complete);
      return;
    }
    unawaited(_end(stretch, fault));
  }

  Future<void> _end(_Stretch stretch, StretchFault? fault) async {
    _stretch = null;
    _kept = _joined(_kept, stretch.words);
    _fault = fault;
    if (_isFinishing) return _complete();
    if (await _isInCall()) {
      if (_done.isCompleted) return;
      _onCall?.call();
      return _complete();
    }
    await _recognizer.cancel();
    if (_done.isCompleted) return;
    if (_isFinishing) return _complete();
    final lasted = _clock.elapsed() - stretch.startedAt;
    final wasTooSoon =
        fault == StretchFault.tooSoon ||
        (fault == null && lasted < const Duration(milliseconds: 500));
    if (stretch.words.isEmpty && wasTooSoon && _retries++ < _mostRetries) {
      _restart = _timers(_rest, () => unawaited(_listen()));
      return;
    }
    if (_endsAfterPause != null || fault?.obstacle != null) {
      return _complete();
    }
    _empty = stretch.words.isEmpty ? _empty + 1 : 0;
    if (_empty >= _mostEmpty || wasTooSoon) return _complete();
    _retries = 0;
    await _listen();
  }

  void _complete() {
    if (_done.isCompleted) return;
    _pause?.cancel();
    _deadline?.cancel();
    _restart?.cancel();
    final all = _all;
    _stretch = null;
    _level.value = 0;
    _text.value = all;
    _done.complete(all);
    unawaited(_release());
  }

  Future<void> _release() async {
    // Or the microphone goes on right after it was turned off.
    // Who started it hears when that failed.
    await _starting?.catchError((Object _) => false);
    await _recognizer.cancel();
    _released.complete();
    _text.close();
  }

  String get _all => _joined(_kept, _stretch?.words ?? '');

  static String _joined(String first, String second) =>
      [first, second].where((part) => part.isNotEmpty).join(' ');
}

final class _Stretch implements StretchListener {
  _Stretch(this._hearing, this.startedAt);

  final Hearing _hearing;
  final Duration startedAt;
  String words = '';
  bool hasEnded = false;

  @override
  void onWords(String words, {required bool isFinal}) =>
      _hearing._onWords(this, words, isFinal: isFinal);

  @override
  void onLevel(double level) => _hearing._onLevel(this, level);

  @override
  void onEnd(StretchFault? fault) => _hearing._onEnd(this, fault);
}
