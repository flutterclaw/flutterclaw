import 'dart:async';
import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:flutter/foundation.dart';

/// The loudness of the voice, as well as it can be told.
///
/// No system says how loud its voice is. Most say when a word begins, and a
/// word is loud at first and then fades. Where not even that is known the value
/// moves slowly around the middle.
final class VoicePulse extends ChangeNotifier
    implements ValueListenable<double> {
  VoicePulse({
    this._clock = const SystemClock(),
    this._repeat = Timer.periodic,
  });

  final Clock _clock;
  final Timer Function(Duration, void Function(Timer)) _repeat;

  static const Duration _step = Duration(milliseconds: 66);

  /// After so long without a word the voice does not tell them.
  static const int _wordless = 700;

  Timer? _timer;
  bool _isSpeaking = false;
  Duration _startedAt = Duration.zero;
  Duration? _wordAt;
  double _peak = 0;
  double _value = 0;

  @override
  double get value => _value;

  void start() {
    _isSpeaking = true;
    _startedAt = _clock.elapsed();
    _wordAt = null;
    _run();
  }

  void word(int length) {
    if (!_isSpeaking) return;
    _wordAt = _clock.elapsed();
    _peak = 0.55 + min(length, 12) / 12 * 0.4;
    _show();
  }

  void stop() {
    _isSpeaking = false;
    _timer?.cancel();
    _timer = null;
    _set(0);
  }

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    _run();
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (hasListeners) return;
    _timer?.cancel();
    _timer = null;
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }

  void _run() {
    if (!_isSpeaking || !hasListeners || _timer != null) return;
    _timer = _repeat(_step, (_) => _show());
  }

  void _show() {
    final now = _clock.elapsed();
    final since = (now - (_wordAt ?? _startedAt)).inMilliseconds;
    if (since > _wordless) {
      final seconds = (now - _startedAt).inMilliseconds / 1000;
      return _set(0.4 + 0.15 * sin(seconds * 2 * pi * 1.1));
    }
    _set(_wordAt == null ? 0.2 : _peak * exp(-since / 260));
  }

  void _set(double value) {
    if (_value == value) return;
    _value = value;
    notifyListeners();
  }
}
