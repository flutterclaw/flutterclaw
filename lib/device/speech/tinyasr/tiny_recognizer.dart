import 'dart:async';
import 'dart:typed_data';

import 'package:fc_native/fc_native.dart';
import 'package:logging/logging.dart';

import '../../../app/services/speech.dart';
import '../../error_kind.dart';
import '../recognizer.dart';
import '../sound.dart';
import '../sound_level.dart';
import 'tiny_asr.dart';

final _log = Logger('phone.tinyasr');

/// Listens with TinyASR when the user has turned it on and its model for the
/// language is there, and otherwise with [_system].
final class ChosenRecognizer implements Recognizer {
  ChosenRecognizer({
    required this._system,
    required this._tiny,
    required this._line,
    required this._sound,
    this._timers = Timer.new,
  });

  final Recognizer _system;
  final TinyAsr _tiny;
  final NativeLine _line;
  final SoundDesk _sound;
  final Timer Function(Duration, void Function()) _timers;

  _TinyStretch? _stretch;

  /// Asks for nothing when TinyASR listens: the microphone asks by itself, and
  /// the recognition of Apple is not needed.
  @override
  Future<SpeechObstacle?> prepare() async =>
      _tiny.isReady ? null : _system.prepare();

  @override
  Future<bool> start(
    StretchListener listener, {
    required String language,
  }) async {
    final wasReady = _tiny.isReady;
    final heard = await _tiny.listen(language);
    if (heard == null) {
      if (wasReady) {
        // Nobody has prepared it.
        final obstacle = await _system.prepare();
        if (obstacle != null) {
          listener.onEnd(_faultOf(obstacle));
          return false;
        }
      }
      return _system.start(listener, language: language);
    }
    final stretch = _stretch = _TinyStretch(this, heard, listener);
    return stretch.begin();
  }

  @override
  Future<void> stop() async =>
      _stretch == null ? await _system.stop() : await _stretch?.stop();

  @override
  Future<void> cancel() async {
    final stretch = _stretch;
    if (stretch == null) return _system.cancel();
    _stretch = null;
    await stretch.cancel();
  }

  static StretchFault _faultOf(SpeechObstacle obstacle) => switch (obstacle) {
    SpeechObstacle.notAllowed => StretchFault.notAllowed,
    SpeechObstacle.unsupported => StretchFault.unsupported,
    SpeechObstacle.busy => StretchFault.busy,
    SpeechObstacle.offline => StretchFault.offline,
  };
}

/// One stretch with TinyASR. Like the recognizers of the systems it ends by
/// itself when nothing is said.
final class _TinyStretch {
  _TinyStretch(this._recognizer, this._heard, this._listener);

  final ChosenRecognizer _recognizer;
  final HeardSound _heard;
  final StretchListener _listener;

  static const Duration _silence = Duration(seconds: 8);

  StreamSubscription<LineEvent>? _events;
  Timer? _patience;
  String _words = '';

  /// The microphone is off, and the last words are on their way.
  bool _isEnding = false;

  /// The listener hears nothing more.
  bool _isOver = false;
  Future<void>? _off;

  Future<bool> begin() async {
    final _TinyStretch(:_recognizer) = this;
    // The recognition of the system sets up the sound by itself, this one not.
    await _recognizer._sound.setUpHearing();
    if (_isOver) return true;
    _events = _recognizer._line.events.listen(_onLine);
    try {
      await _recognizer._line.start(isCall: false);
    } on NativeException catch (error) {
      if (_isOver) return true;
      _log.warning('The microphone does not begin: ${kindOf(error)}');
      await _end(switch (error.code) {
        NativeErrorCode.permission => StretchFault.notAllowed,
        NativeErrorCode.unsupported => StretchFault.unsupported,
        _ => StretchFault.busy,
      });
      return false;
    }
    if (_isOver || _isEnding) {
      await _recognizer._line.stop();
    } else {
      _waitForWords();
    }
    return true;
  }

  void _waitForWords() {
    _patience?.cancel();
    _patience = _recognizer._timers(_silence, () => unawaited(stop()));
  }

  void _onLine(LineEvent event) {
    if (_isEnding || _isOver) return;
    switch (event) {
      case LineHeard(:final pcm):
        _listener.onLevel(loudnessOf(pcm));
        unawaited(_hear(pcm));
      case LineBroken(:final message):
        _log.warning('The microphone broke: $message');
        unawaited(_end(StretchFault.busy));
      case LineQuiet():
        break;
    }
  }

  Future<void> _hear(Uint8List pcm) async {
    try {
      final words = await _heard.hear(pcm);
      if (_isOver || _isEnding || words == _words) return;
      _words = words;
      _waitForWords();
      _listener.onWords(words, isFinal: false);
    } on NativeException catch (error) {
      if (_isOver || _isEnding) return;
      _log.warning('TinyASR does not go on: ${kindOf(error)}');
      await _end(StretchFault.busy);
    }
  }

  /// Turns the microphone off, and gives the last words.
  Future<void> stop() async {
    if (_isEnding || _isOver) return;
    _isEnding = true;
    await _turnOff();
    String? words;
    try {
      words = await _heard.finish();
    } on NativeException catch (error) {
      _log.warning('The last words are lost: ${kindOf(error)}');
    }
    if (_isOver) return;
    _isOver = true;
    _forget();
    _listener.onWords(words ?? _words, isFinal: true);
  }

  Future<void> _end(StretchFault fault) async {
    if (_isOver) return;
    _isOver = true;
    _forget();
    await _turnOff();
    if (!_isEnding) await _heard.drop();
    _listener.onEnd(fault);
  }

  Future<void> cancel() async {
    final wasOver = _isOver;
    _isOver = true;
    await _turnOff();
    // While it ends, `stop` gives the sound back.
    if (!wasOver && !_isEnding) await _heard.drop();
  }

  void _forget() {
    if (_recognizer._stretch == this) _recognizer._stretch = null;
  }

  Future<void> _turnOff() => _off ??= _silenceMicrophone();

  Future<void> _silenceMicrophone() async {
    _patience?.cancel();
    unawaited(_events?.cancel());
    try {
      await _recognizer._line.stop();
    } on NativeException catch (error) {
      _log.warning('The microphone does not end: ${kindOf(error)}');
    }
  }
}
