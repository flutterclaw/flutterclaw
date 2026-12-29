import 'dart:async';
import 'dart:collection';
import 'dart:math';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:flutter/foundation.dart';

/// Loudness of [pcm], 16 bits per sample, as the ear takes it: 0 for a quiet
/// room and 1 for somebody who speaks up.
double loudnessOf(Uint8List pcm) {
  final data = ByteData.sublistView(pcm);
  final count = pcm.length ~/ 2;
  if (count == 0) return 0;
  var sum = 0.0;
  for (var i = 0; i < count; i++) {
    final sample = data.getInt16(i * 2, Endian.little) / 32768;
    sum += sample * sample;
  }
  final decibels = 10 * log(max(sum / count, 1e-10)) / ln10;
  return ((decibels + 50) / 35).clamp(0, 1);
}

/// The loudness of sound at the moment it is heard. It is given much faster than
/// it is played.
final class PlayedLevel extends ChangeNotifier
    implements ValueListenable<double> {
  PlayedLevel({
    required this.samplesPerSecond,
    this._clock = const SystemClock(),
    this._repeat = Timer.periodic,
  });

  final int samplesPerSecond;
  final Clock _clock;
  final Timer Function(Duration, void Function(Timer)) _repeat;

  static const Duration _step = Duration(milliseconds: 60);

  /// Loudness for every [_step] that is still to come.
  final Queue<double> _coming = Queue();
  Uint8List _rest = Uint8List(0);
  Duration _startedAt = Duration.zero;
  int _passed = 0;
  Timer? _timer;
  double _value = 0;

  @override
  double get value => _value;

  void add(Uint8List pcm) {
    if (_coming.isEmpty) {
      _startedAt = _clock.elapsed();
      _passed = 0;
    }
    final all =
        (BytesBuilder(copy: false)
              ..add(_rest)
              ..add(pcm))
            .takeBytes();
    final size = samplesPerSecond * 2 * _step.inMilliseconds ~/ 1000;
    var at = 0;
    for (; at + size <= all.length; at += size) {
      _coming.add(loudnessOf(Uint8List.sublistView(all, at, at + size)));
    }
    _rest = Uint8List.sublistView(all, at);
    _run();
  }

  void clear() {
    _coming.clear();
    _rest = Uint8List(0);
    _run();
  }

  /// Costs nothing while nobody looks or nothing is played.
  void _run() {
    if (_coming.isEmpty || !hasListeners) {
      _timer?.cancel();
      _timer = null;
      if (_coming.isEmpty) _set(0);
      return;
    }
    _timer ??= _repeat(_step, (_) => _look());
  }

  void _look() {
    final now = (_clock.elapsed() - _startedAt).inMilliseconds;
    final due = now ~/ _step.inMilliseconds + 1;
    double? level;
    while (_passed < due && _coming.isNotEmpty) {
      level = _coming.removeFirst();
      _passed++;
    }
    if (level != null) _set(level);
    if (_coming.isEmpty) _run();
  }

  void _set(double value) {
    if (_value == value) return;
    _value = value;
    notifyListeners();
  }

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    _run();
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    _run();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
