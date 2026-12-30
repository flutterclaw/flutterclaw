import 'dart:async';

import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../../app/services/speech.dart';
import '../outside/lost_answer.dart';

final _log = Logger('phone.speech');

/// Turns what the microphone hears into words, for one stretch at a time. The
/// system ends a stretch when it wants to, often after a short silence.
abstract interface class Recognizer {
  /// Asks for the permission if that never happened. Returns what is in the
  /// way, or null.
  Future<SpeechObstacle?> prepare();

  /// Turns the microphone on. [listener] hears about it until its
  /// [StretchListener.onEnd]. False when the system did not begin.
  Future<bool> start(StretchListener listener, {required String language});

  /// Ends the stretch. The last words can still come.
  Future<void> stop();

  /// Turns the microphone off and forgets the stretch. The listener hears
  /// nothing more.
  Future<void> cancel();
}

abstract interface class StretchListener {
  /// Everything that was said in this stretch so far.
  void onWords(String words, {required bool isFinal});

  /// From 0 to 1.
  void onLevel(double level);

  void onEnd(StretchFault? fault);
}

/// Why a stretch ended without the user or the listener wanting it.
enum StretchFault {
  /// It began too soon after the last one.
  tooSoon(null),
  notAllowed(SpeechObstacle.notAllowed),
  unsupported(SpeechObstacle.unsupported),
  busy(SpeechObstacle.busy),
  offline(SpeechObstacle.offline);

  const StretchFault(this.obstacle);

  final SpeechObstacle? obstacle;
}

/// The recognition of the system through the plugin speech_to_text.
final class SystemRecognizer implements Recognizer {
  SystemRecognizer({
    required this._isAndroid,
    this._patience = const Duration(seconds: 10),
    SpeechToText? plugin,
  }) : _plugin = plugin ?? SpeechToText();

  final SpeechToText _plugin;
  final bool _isAndroid;

  /// Whoever waits keeps the voice silent and the microphone from others.
  final Duration _patience;

  StretchListener? _listener;
  StretchFault? _fault;

  @override
  Future<SpeechObstacle?> prepare() async {
    try {
      final answer = unlessLost(
        _plugin.initialize(
          onStatus: _onStatus,
          onError: _onError,
          // Or Android asks for the devices nearby together with the
          // microphone.
          options: [SpeechToText.androidNoBluetooth],
        ),
        orElse: () => false,
        grace: _patience,
      );
      final isReady = await answer.timeout(
        _patience,
        // Only a question to the user may take as long as they like.
        onTimeout: () async {
          if (await _plugin.hasPermission.timeout(_patience)) {
            throw TimeoutException(null);
          }
          return answer;
        },
      );
      if (isReady) return null;
      return await _plugin.hasPermission
          ? SpeechObstacle.unsupported
          : SpeechObstacle.notAllowed;
    } on PlatformException catch (error) {
      _log.warning('preparing: ${error.code}');
      return error.code == 'multipleRequests'
          ? SpeechObstacle.busy
          : SpeechObstacle.unsupported;
    } on MissingPluginException {
      return SpeechObstacle.unsupported;
    } on TimeoutException {
      _log.warning('preparing: the recognition does not answer');
      return SpeechObstacle.busy;
    }
  }

  @override
  Future<bool> start(
    StretchListener listener, {
    required String language,
  }) async {
    _fault = null;
    _listener = listener;
    try {
      final Future<void> beginning = _plugin.listen(
        onResult: (result) =>
            _listenerIf(listener)
                ?.onWords(result.recognizedWords, isFinal: result.finalResult),
        onSoundLevelChange: (level) =>
            _listenerIf(listener)?.onLevel(_loudness(level)),
        // The plugin's own pause also ends it when nobody has begun to speak.
        listenOptions: SpeechListenOptions(
          listenMode: ListenMode.dictation,
          autoPunctuation: true,
          localeId: language,
        ),
      );
      await beginning.timeout(
        _patience,
        onTimeout: () {
          _log.warning('the recognition does not answer');
          // Should it begin after all, nobody would turn it off.
          beginning.then((_) {
            if (_listener == null) unawaited(cancel());
          }, onError: (Object _) {}).ignore();
        },
      );
    } on ListenFailedException catch (error) {
      // iOS has no recognizer for the language.
      _log.warning('listening: ${error.message}');
      _fault = StretchFault.unsupported;
    } on MissingPluginException {
      _fault = StretchFault.unsupported;
    }
    // The plugin does not return whether it worked.
    if (_plugin.isListening) return true;
    if (_listenerIf(listener) == null) return true;
    _listener = null;
    listener.onEnd(_fault ?? StretchFault.busy);
    return false;
  }

  @override
  Future<void> stop() => _quietly(_plugin.stop);

  @override
  Future<void> cancel() {
    _listener = null;
    return _quietly(_plugin.cancel);
  }

  StretchListener? _listenerIf(StretchListener listener) =>
      _listener == listener ? listener : null;

  void _onStatus(String status) {
    if (status != SpeechToText.doneStatus) return;
    _end();
  }

  void _onError(SpeechRecognitionError error) {
    _log.info('recognition: ${error.errorMsg}');
    _fault = faultOf(error.errorMsg);
    _end();
  }

  void _end() {
    final listener = _listener;
    _listener = null;
    listener?.onEnd(_fault);
  }

  /// Decibels, which each system counts in its own way.
  double _loudness(double level) =>
      (_isAndroid ? (level + 2) / 12 : (level + 50) / 42).clamp(0, 1);

  Future<void> _quietly(Future<void> Function() call) async {
    try {
      await call().timeout(_patience);
    } on TimeoutException {
      _log.warning('ending: the recognition does not answer');
    } on PlatformException catch (error) {
      _log.warning('ending: ${error.code}');
    } on MissingPluginException {
      _log.warning('ending: there is no recognition');
    }
  }
}

/// Null when the user simply said nothing, or nothing that could be understood.
StretchFault? faultOf(String message) => switch (message) {
  'error_client' ||
  'error_busy' ||
  'error_request_cancelled' ||
  'error_speech_recognizer_already_active' ||
  'error_too_many_requests' => StretchFault.tooSoon,
  'error_permission' ||
  'error_speech_recognizer_disabled' ||
  'error_speech_recognizer_request_not_authorized' => StretchFault.notAllowed,
  'error_language_not_supported' ||
  'error_language_unavailable' ||
  'error_assets_not_installed' => StretchFault.unsupported,
  'error_audio_error' || 'error_listen_failed' => StretchFault.busy,
  'error_network' ||
  'error_network_timeout' ||
  'error_server' ||
  'error_server_disconnected' => StretchFault.offline,
  // What the system of Apple says about its connections.
  _ when RegExp(r'^error_unknown \(-10\d\d\)$').hasMatch(message) =>
    StretchFault.offline,
  _ => null,
};
