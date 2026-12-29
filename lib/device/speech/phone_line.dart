import 'dart:async';

import 'package:fc_client/fc_client.dart' show LiveValue;
import 'package:fc_core/fc_core.dart';
import 'package:fc_native/fc_native.dart';
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

import '../../app/services/call_line.dart';
import '../../app/services/speech.dart';
import '../error_kind.dart';
import 'call_tones.dart';
import 'sound.dart';
import 'sound_level.dart';

final _log = Logger('phone.line');

/// The line of a call on this phone. Nothing of it is on between two calls.
final class PhoneLine implements CallLine {
  PhoneLine({
    required this._native,
    required this._sound,
    required this._silence,
    required this._keepAwake,
    this._clock = const SystemClock(),
    this._timers = Timer.new,
    this._repeat = Timer.periodic,
  });

  final NativeLine _native;
  final SoundDesk _sound;

  /// Ends what is heard or read aloud.
  final Future<void> Function() _silence;
  final Future<void> Function({required bool isOn}) _keepAwake;
  final Clock _clock;
  final Timer Function(Duration, void Function()) _timers;
  final Timer Function(Duration, void Function(Timer)) _repeat;
  final Mutex _mutex = Mutex();
  _OpenLine? _open;

  @override
  Future<OpenLine> open() => _mutex.run(() async {
    await _open?._end();
    await _silence();
    if (await _sound.isInCall() || !await _sound.take(SoundUse.call)) {
      await _sound.release(SoundUse.call);
      throw const SpeechUnavailable(SpeechObstacle.busy);
    }
    final line = _OpenLine(this);
    try {
      await _native.start();
    } on NativeException catch (error) {
      await line._end();
      throw SpeechUnavailable(switch (error.code) {
        NativeErrorCode.permission => SpeechObstacle.notAllowed,
        NativeErrorCode.unsupported => SpeechObstacle.unsupported,
        _ => SpeechObstacle.busy,
      });
    }
    // Something else may have taken the sound while the user was asked.
    if (line._isOver) throw const SpeechUnavailable(SpeechObstacle.busy);
    _sound.isCalling = true;
    await _setAwake(isOn: true);
    return _open = line;
  });

  Future<void> close() async => _open?._end();

  Future<void> _setAwake({required bool isOn}) =>
      _wish(() => _keepAwake(isOn: isOn));

  static Future<void> _wish(Future<void> Function() call) async {
    try {
      await call();
    } on Exception catch (error) {
      _log.warning('The phone did not follow: ${kindOf(error)}');
    }
  }
}

final class _OpenLine implements OpenLine {
  _OpenLine(this._phone) {
    _subscriptions = [
      _phone._native.events.listen(_onLine),
      _phone._sound.events.listen(_onSound),
    ];
  }

  final PhoneLine _phone;
  late final List<StreamSubscription<Object?>> _subscriptions;
  final StreamController<Uint8List> _heard = StreamController.broadcast(
    sync: true,
  );
  final Completer<SpeechBreak> _broken = Completer();
  bool _isMuted = false;
  bool _isOver = false;

  /// While a tone is heard, which the model would take for the user.
  Future<void>? _ringing;

  /// So late the last of a tone is heard, on slow phones and in headphones.
  static const Duration _late = Duration(milliseconds: 250);

  @override
  Stream<Uint8List> get heard => _heard.stream;

  @override
  final ValueNotifier<double> heardLevel = ValueNotifier(0);

  @override
  final LiveValue<bool> isPlaying = LiveValue(false);

  @override
  late final PlayedLevel playedLevel = PlayedLevel(
    samplesPerSecond: 24000,
    clock: _phone._clock,
    repeat: _phone._repeat,
  );

  @override
  Future<SpeechBreak> get broken => _broken.future;

  void _onLine(LineEvent event) {
    if (_isOver) return;
    switch (event) {
      case LineHeard(:final pcm):
        if (_isMuted || _ringing != null) return;
        heardLevel.value = loudnessOf(pcm);
        _heard.add(pcm);
      case LineQuiet():
        isPlaying.value = false;
      case LineBroken(:final message):
        _log.warning('The line broke: $message');
        _break(SpeechBreak.interrupted);
    }
  }

  void _onSound(SoundEvent event) => switch (event) {
    SoundEvent.lost ||
    SoundEvent.lostBriefly => _break(SpeechBreak.interrupted),
    SoundEvent.headphonesGone => _break(SpeechBreak.headphonesGone),
    SoundEvent.back => null,
  };

  void _break(SpeechBreak reason) {
    if (_isOver) return;
    _broken.complete(reason);
    unawaited(_end());
  }

  @override
  void play(Uint8List pcm) {
    if (_isOver) return;
    isPlaying.value = true;
    playedLevel.add(pcm);
    unawaited(PhoneLine._wish(() => _phone._native.play(pcm)));
  }

  @override
  void ring(CallTone tone) {
    if (_isOver) return;
    hush();
    heardLevel.value = 0;
    late final Future<void> mine;
    mine = _ringing = _ring(tone).whenComplete(() {
      if (identical(_ringing, mine)) _ringing = null;
    });
  }

  Future<void> _ring(CallTone tone) async {
    if (await _phone._sound.isSilent()) return;
    final end = Completer<void>();
    _phone._timers(lengthOf(tone) + _late, end.complete);
    await PhoneLine._wish(() => _phone._native.play(samplesOf(tone)));
    await end.future;
  }

  @override
  void hush() {
    if (_isOver) return;
    isPlaying.value = false;
    playedLevel.clear();
    unawaited(PhoneLine._wish(_phone._native.hush));
  }

  @override
  set isMuted(bool value) {
    if (_isOver || value == _isMuted) return;
    _isMuted = value;
    heardLevel.value = 0;
    unawaited(PhoneLine._wish(() => _phone._native.setMuted(isMuted: value)));
  }

  @override
  Future<void> close() => _end();

  Future<void>? _ending;
  Future<void> _end() => _ending ??= _phone._sound.endingCall = _close();

  Future<void> _close() async {
    _isOver = true;
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    isPlaying.value = false;
    heardLevel.value = 0;
    playedLevel.clear();
    unawaited(_heard.close());
    // Nobody hears the last tone when something else has the sound.
    if (!_broken.isCompleted) await _ringing;
    _phone._sound.isCalling = false;
    await PhoneLine._wish(_phone._native.stop);
    await _phone._setAwake(isOn: false);
    await _phone._sound.release(SoundUse.call);
    if (identical(_phone._open, this)) _phone._open = null;
  }
}
