import 'dart:async';
import 'dart:collection';

import 'package:fc_native/fc_native.dart';
import 'package:logging/logging.dart';

import '../../app/services/speech.dart';
import '../error_kind.dart';
import 'voice_engine.dart';

final _log = Logger('phone.voice');

/// The voices of the phone over fc_native. Listens to them only while something
/// is read.
final class SystemVoice implements VoiceEngine {
  SystemVoice(this._native, {required this._nameOf});

  final NativeSpeaker _native;

  /// Names the voices of a language that have none, by their number. The names
  /// on Android are technical, such as `en-us-x-sfg-local`.
  final String Function(int number) _nameOf;

  /// The slowest answer comes from Android: 10 seconds for an engine that never
  /// answers, after one that crashed.
  static const Duration _patience = Duration(seconds: 15);

  /// Names a sentence for the whole life of the app, so that nothing about one
  /// that was stopped can be taken for another.
  static int _count = 0;

  final Queue<_Sentence> _given = Queue();
  StreamSubscription<VoiceEvent>? _events;
  VoiceListener? _listener;

  /// The languages of the voices, as long as nothing says that they changed.
  Future<List<String>>? _languages;
  int _run = 0;

  @override
  set listener(VoiceListener? value) => _listener = value;

  @override
  Future<List<Voice>> voices() async {
    final found = await _guard(_native.voices);
    _languages = Future.value([for (final voice in found) voice.language]);
    final numbers = <String, int>{};
    return [
      for (final NativeVoice(:id, :name, :language) in found)
        Voice(
          id: id,
          name:
              name ?? _nameOf(numbers[language] = (numbers[language] ?? 0) + 1),
          language: language,
        ),
    ];
  }

  @override
  Future<void> add(String text, VoiceChoice choice) async {
    final run = _run;
    final languages = await (_languages ??= _askLanguages());
    if (run != _run) return;
    final language = closestLanguage(choice.language, languages);
    if (language == null) throw _unsupported;
    final sentence = _Sentence('sentence-${_count++}');
    _given.add(sentence);
    _events ??= _native.events.listen(_onEvent, onError: _onError);
    try {
      await _guard(
        () => _native.speak(
          NativeSentence(
            id: sentence.id,
            text: text,
            voiceId: choice.voiceId,
            language: language,
            speed: choice.speed,
          ),
        ),
      );
    } on SpeechUnavailable {
      // The user may install a voice or choose another engine, and try again.
      _languages = null;
      if (run != _run) return;
      _given.remove(sentence);
      _listenLess();
      rethrow;
    }
  }

  @override
  Future<void> stop() async {
    _run++;
    _given.clear();
    _listenLess();
    await _guard(_native.stop);
  }

  Future<List<String>> _askLanguages() async {
    try {
      final voices = await _guard(_native.voices);
      return [for (final voice in voices) voice.language];
    } on SpeechUnavailable {
      _languages = null;
      rethrow;
    }
  }

  void _onEvent(VoiceEvent event) {
    final sentence = switch (event) {
      VoiceStarted(:final id) ||
      VoiceReached(:final id) ||
      VoiceEnded(:final id) ||
      VoiceFailed(:final id) => _find(id),
    };
    // One that was stopped.
    if (sentence == null) return;
    switch (event) {
      case VoiceStarted():
        _start(sentence);
      case VoiceReached(:final from, :final to):
        _listener?.onWord(to - from);
      case VoiceEnded():
        // An engine that finds nothing to say in a text only tells the end.
        _start(sentence);
        _given.remove(sentence);
        _listener?.onEnd();
        _tellFailure();
      case VoiceFailed(:final fault):
        sentence.fault = fault;
        _tellFailure();
    }
    _listenLess();
  }

  void _start(_Sentence sentence) {
    if (sentence.hasStarted) return;
    sentence.hasStarted = true;
    _listener?.onStart();
  }

  /// Android fetches a sentence while it reads the one before, and may tell that
  /// this failed before the other has ended.
  void _tellFailure() {
    final fault = _given.firstOrNull?.fault;
    if (fault == null) return;
    _given.removeFirst();
    _listener?.onFail(switch (fault) {
      VoiceFault.offline => SpeechObstacle.offline,
      VoiceFault.failed => SpeechObstacle.unsupported,
    });
  }

  void _onError(Object error) {
    _log.warning('the voice is not heard any more: ${kindOf(error)}');
  }

  _Sentence? _find(String id) {
    for (final sentence in _given) {
      if (sentence.id == id) return sentence;
    }
    return null;
  }

  void _listenLess() {
    if (_given.isNotEmpty) return;
    unawaited(_events?.cancel());
    _events = null;
  }

  static const _unsupported = SpeechUnavailable(SpeechObstacle.unsupported);

  Future<T> _guard<T>(Future<T> Function() call) async {
    try {
      return await call().timeout(_patience);
    } on TimeoutException {
      _log.warning('the voice does not answer');
    } on NativeException catch (error) {
      _log.warning('the voice failed: $error');
    }
    throw _unsupported;
  }
}

final class _Sentence {
  _Sentence(this.id);

  final String id;
  bool hasStarted = false;

  /// Why it will not be read, once that is known.
  VoiceFault? fault;
}
