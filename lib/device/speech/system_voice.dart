import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:logging/logging.dart';

import '../../app/services/speech.dart';
import 'voice_engine.dart';

final _log = Logger('phone.voice');

/// The voice of the system through the plugin flutter_tts. There may only be
/// one: the plugin tells only the last one what happens.
final class SystemVoice implements VoiceEngine {
  SystemVoice({
    required this._isAndroid,
    required this._nameOf,
    FlutterTts? tts,
  }) : _tts = tts ?? FlutterTts() {
    _tts
      ..setStartHandler(() => _listener?.onStart())
      ..setCompletionHandler(() => _listener?.onEnd())
      ..setErrorHandler((_) => _listener?.onFail())
      ..setProgressHandler((_, _, _, word) => _listener?.onWord(word.length));
  }

  final FlutterTts _tts;
  final bool _isAndroid;

  /// Names the voices of a language that have none, by their number. The names
  /// on Android are technical, such as `en-us-x-sfg-local`.
  final String Function(int number) _nameOf;

  /// Where there is no voice at all the plugin never answers.
  static const Duration _patience = Duration(seconds: 10);

  VoiceListener? _listener;
  Future<List<Voice>>? _voices;
  VoiceChoice? _applied;
  int _run = 0;

  @override
  set listener(VoiceListener? value) => _listener = value;

  @override
  Future<List<Voice>> voices() async {
    final asking = _voices ??= _prepare();
    try {
      return await asking;
    } on Object {
      // The user may install a voice and try again.
      if (_voices == asking) _voices = null;
      rethrow;
    }
  }

  @override
  Future<void> add(String text, VoiceChoice choice) async {
    final run = _run;
    final voices = await this.voices();
    if (run != _run) return;
    await _guard(() => _choose(choice, voices));
    if (run != _run) return;
    final isTaken = await _guard(() => _tts.speak(text));
    if (isTaken != 1) throw _unsupported;
  }

  @override
  Future<void> stop() async {
    _run++;
    if (_voices == null) return;
    await _guard(_tts.stop);
  }

  Future<List<Voice>> _prepare() => _guard(() async {
    final found = await _tts.getVoices;
    if (found is! List || found.isEmpty) throw _unsupported;
    if (_isAndroid) {
      // Adds what comes next to the queue of the system.
      await _tts.setQueueMode(1);
    } else {
      // Or every sentence gives the sound back when it ends.
      await _tts.autoStopSharedSession(false);
    }
    final voices = _isAndroid ? _onAndroid(found) : _onIos(found);
    if (voices.isEmpty) throw _unsupported;
    return voices;
  });

  Future<void> _choose(VoiceChoice choice, List<Voice> voices) async {
    if (_applied != choice) {
      _applied = null;
      if (!await _setVoice(choice, voices)) {
        final language = closestLanguage(
          choice.language,
          voices.map((voice) => voice.language),
        );
        if (language == null) throw _unsupported;
        if (await _tts.setLanguage(language) != 1) throw _unsupported;
      }
      await _tts.setSpeechRate(rateOf(choice.speed, isAndroid: _isAndroid));
      _applied = choice;
    }
  }

  /// False when none is chosen, or it was removed from the phone.
  Future<bool> _setVoice(VoiceChoice choice, List<Voice> voices) async {
    final voice = voices.where((voice) => voice.id == choice.voiceId);
    if (voice.isEmpty) return false;
    final Voice(:id, :name, :language) = voice.first;
    final isSet = await _tts.setVoice(
      _isAndroid
          ? {'name': id, 'locale': language}
          : {'identifier': id, 'name': name, 'locale': language},
    );
    return isSet == 1;
  }

  List<Voice> _onAndroid(List<Object?> found) {
    final voices = [
      for (final voice in found.whereType<Map<Object?, Object?>>())
        if (voice
            case {'name': final String name, 'locale': final String locale}
            when !'${voice['features']}'.split('\t').contains('notInstalled'))
          (name: name, locale: locale),
    ]..sort((a, b) => a.name.compareTo(b.name));
    final numbers = <String, int>{};
    return [
      for (final (:name, :locale) in voices)
        Voice(
          id: name,
          name: _nameOf(numbers[locale] = (numbers[locale] ?? 0) + 1),
          language: locale,
        ),
    ];
  }

  static List<Voice> _onIos(List<Object?> found) => [
    for (final voice in found.whereType<Map<Object?, Object?>>())
      if (voice case {
        'identifier': final String id,
        'name': final String name,
        'locale': final String locale,
      })
        Voice(id: id, name: name, language: locale),
  ];

  static const _unsupported = SpeechUnavailable(SpeechObstacle.unsupported);

  Future<T> _guard<T>(Future<T> Function() call) async {
    try {
      return await call().timeout(_patience);
    } on SpeechUnavailable {
      rethrow;
    } on TimeoutException {
      _log.warning('the voice does not answer');
    } on PlatformException catch (error) {
      _log.warning('the voice failed: ${error.code}');
    } on MissingPluginException {
      _log.warning('there is no voice here');
    }
    throw _unsupported;
  }
}

/// The plugin counts from 0 to 1 with the normal speed at 0.5. Android takes
/// that as a factor. The scale of iOS is much steeper above the middle.
double rateOf(double speed, {required bool isAndroid}) {
  final factor = speed.clamp(0.25, 3).toDouble();
  if (isAndroid || factor <= 1) return factor / 2;
  return 0.5 + (factor - 1) * 0.12;
}
