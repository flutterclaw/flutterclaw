import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

import '../../app/services/speech.dart';
import '../error_kind.dart';
import 'hearing.dart';
import 'recognizer.dart';
import 'sound.dart';
import 'spoken_text.dart';
import 'voice_box.dart';
import 'voice_engine.dart';
import 'voice_pulse.dart';

final _log = Logger('phone.speech');

/// The ear and the voice of the app, never both at once: the microphone would
/// hear the voice, and no recognizer of the system can tell them apart.
///
/// Opens nothing before it is used.
final class PhoneSpeech implements Speech {
  PhoneSpeech({
    required VoiceEngine voice,
    required this._recognizer,
    required this._sound,
    required this._choice,
    required this._languages,
    required this._offline,
    required this._keepAwake,
    this._play,
    VoicePulse? pulse,
    this._timers = Timer.new,
    this._clock = const SystemClock(),
  }) : _voice = voice {
    _box = VoiceBox(
      voice,
      before: _beforeSpeaking,
      after: _afterSpeaking,
      pulse: pulse,
      timers: _timers,
    );
    _subscription = _sound.events.listen(_onSound);
  }

  final VoiceEngine _voice;
  final Recognizer _recognizer;
  final SoundDesk _sound;

  /// What the user has chosen, asked anew every time.
  final VoiceChoice Function() _choice;

  /// Those the phone can recognize. Empty when it does not say.
  final Future<List<String>> Function() _languages;

  /// Those it recognizes without a network. Null when it does not say.
  final Future<List<String>?> Function() _offline;
  final Future<void> Function({required bool isOn}) _keepAwake;

  /// Completes when the tone was heard.
  final Future<void> Function(CallTone tone)? _play;
  final Timer Function(Duration, void Function()) _timers;
  final Clock _clock;

  late final VoiceBox _box;
  late final StreamSubscription<SoundEvent> _subscription;
  final StreamController<SpeechBreak> _breaks = StreamController.broadcast(
    sync: true,
  );
  final Mutex _ear = Mutex();
  Hearing? _hearing;
  Timer? _givingBack;
  bool _isInTalk = false;

  /// While the last tone of a talk needs the sound of it.
  bool _isClosingCall = false;

  /// While the microphone goes from one [Hearing] to the next.
  bool _isTurning = false;

  /// Other sounds would jump up and down between two sentences.
  static const Duration _between = Duration(milliseconds: 400);

  /// So long turning the microphone on or off may take. A part of the system that
  /// never answers would keep the ear from everybody until the app is closed.
  static const Duration _patience = Duration(seconds: 15);

  @override
  Live<bool> get isSpeaking => _box.isSpeaking;

  @override
  ValueListenable<double> get voiceLevel => _box.pulse;

  @override
  Stream<SpeechBreak> get breaks => _breaks.stream;

  /// Whether the user speaks to the app now, or is asked whether they may.
  bool get isHearing => _box.isHeld;

  @override
  Future<Listening> listen({
    Duration? endsAfterPause,
    bool opensCall = false,
  }) => _ear.run(() async {
    _isTurning = _box.isHeld = true;
    var isGivenUp = false;
    try {
      await _finish();
      // No limit here, nor on [Hearing.begin]: the user may be reading what the
      // system asks. The recognizers limit what nobody has to answer.
      final obstacle = await _recognizer.prepare();
      if (obstacle != null) throw SpeechUnavailable(obstacle);
      await _within(
        _takeSound(opensCall: opensCall, isGivenUp: () => isGivenUp),
      );
      final hearing = Hearing(
        _recognizer,
        language: _choice().language,
        endsAfterPause: endsAfterPause,
        isInCall: _sound.isInCall,
        onCall: () => _breaks.add(SpeechBreak.interrupted),
        timers: _timers,
        clock: _clock,
      );
      _hearing = hearing;
      unawaited(hearing.released.then((_) => _onReleased(hearing)));
      if (!await hearing.begin()) {
        final obstacle = hearing.obstacle ?? SpeechObstacle.busy;
        await hearing.cancel();
        throw SpeechUnavailable(obstacle);
      }
      return hearing;
    } on Object {
      isGivenUp = true;
      _drop();
      rethrow;
    } finally {
      _isTurning = false;
      if (_hearing == null) _box.isHeld = false;
    }
  });

  Future<void> _takeSound({
    required bool opensCall,
    required bool Function() isGivenUp,
  }) async {
    if (await _sound.isInCall() || isGivenUp()) {
      throw const SpeechUnavailable(SpeechObstacle.busy);
    }
    if (opensCall) await _ring(CallTone.begun);
    if (!isGivenUp()) await _sound.take(SoundUse.hearing);
  }

  /// Forgets a microphone that did not do what it was told. Nothing waits for it.
  void _drop() {
    final hearing = _hearing;
    _hearing = null;
    if (!_isTurning) _box.isHeld = false;
    hearing?.cancel().ignore();
    _sound.release(SoundUse.hearing).ignore();
  }

  /// [work], or a [SpeechUnavailable] when it takes longer than [_patience].
  Future<T> _within<T>(Future<T> work) {
    final result = Completer<T>();
    final timer = _timers(
      _patience,
      () => result.completeError(
        const SpeechUnavailable(SpeechObstacle.busy),
        StackTrace.current,
      ),
    );
    work.then(
      (value) {
        if (result.isCompleted) return;
        timer.cancel();
        result.complete(value);
      },
      onError: (Object error, StackTrace stack) {
        if (result.isCompleted) return;
        timer.cancel();
        result.completeError(error, stack);
      },
    );
    return result.future;
  }

  /// Like [_within], for what ends something: what comes after goes on either way.
  Future<void> _patiently(Future<void> work) async {
    try {
      await _within(work);
    } on Object catch (error) {
      _log.warning('ending: ${kindOf(error)}');
    }
  }

  @override
  Future<void> closeCall() {
    _isClosingCall = true;
    return _ear.run(() async {
      try {
        await _finish();
        await _patiently(_farewell());
      } finally {
        _isClosingCall = false;
        if (!_isInTalk) await _patiently(_sound.release(SoundUse.talk));
      }
    });
  }

  Future<void> _farewell() async {
    if (await _sound.isInCall()) return;
    if (await _sound.take(SoundUse.talk)) await _ring(CallTone.ended);
  }

  Future<void> _ring(CallTone tone) async {
    if (!await _sound.isSilent()) await _play?.call(tone);
  }

  /// The words of a dictation are not lost because something else begins.
  Future<void> _finish() async {
    final hearing = _hearing;
    if (hearing != null) {
      await _patiently(hearing.finish().then((_) => hearing.released));
      if (identical(_hearing, hearing)) _drop();
    }
    await _patiently(_box.stop());
  }

  /// Ends what is heard or read aloud, and leaves the sound to somebody else.
  Future<void> silence() => _ear.run(() async {
    await _finish();
    if (_givingBack case final timer? when timer.isActive) {
      timer.cancel();
      await _patiently(_sound.release(SoundUse.voice));
    }
  });

  void _onReleased(Hearing hearing) {
    if (_hearing != hearing) return;
    _hearing = null;
    unawaited(_sound.release(SoundUse.hearing));
    if (!_isTurning) _box.isHeld = false;
  }

  @override
  Future<void> say(String text) async {
    await speak(text);
  }

  /// Like [say], in another [language], for one that can be called off.
  Future<SpokenEnd> speak(
    String text, {
    String? language,
    CancelToken? cancel,
  }) async {
    final choice = language == null ? _choice() : await _choiceFor(language);
    return _box.say(spokenParts(text), choice, cancel: cancel);
  }

  /// Keeps the voice of the user where it speaks [language].
  Future<VoiceChoice> _choiceFor(String language) async {
    final chosen = _choice();
    final voices = await _voice.voices();
    final isFitting = voices.any(
      (voice) =>
          voice.id == chosen.voiceId &&
          closestLanguage(language, [voice.language]) != null,
    );
    return VoiceChoice(
      language: language,
      voiceId: isFitting ? chosen.voiceId : null,
      speed: chosen.speed,
    );
  }

  @override
  Future<void> hush() => _box.stop();

  @override
  Future<List<Voice>> voices() => _voice.voices();

  @override
  Future<bool?> writesDown() async {
    final offline = await _offline();
    return offline == null
        ? null
        : closestLanguage(_choice().language, offline) != null;
  }

  /// Most phones that read a language aloud also understand it, so the voices
  /// have to do where the phone does not say.
  @override
  Future<List<String>> languages() async {
    final known = await _languages();
    if (known.isNotEmpty) return known;
    return {for (final voice in await voices()) voice.language}.toList();
  }

  @override
  set isInTalk(bool value) {
    if (_isInTalk == value) return;
    _isInTalk = value;
    if (value) {
      unawaited(_sound.take(SoundUse.talk));
    } else if (!_isClosingCall) {
      unawaited(_sound.release(SoundUse.talk));
    }
    unawaited(_setAwake(isOn: value));
  }

  Future<void> close() => _closing ??= _close();
  Future<void>? _closing;

  Future<void> _close() async {
    isInTalk = false;
    await _hearing?.cancel();
    await _box.close();
    if (_givingBack case final timer? when timer.isActive) {
      timer.cancel();
      await _sound.release(SoundUse.voice);
    }
    await _subscription.cancel();
    await _breaks.close();
  }

  Future<void> _setAwake({required bool isOn}) async {
    try {
      await _keepAwake(isOn: isOn);
    } on Exception catch (error) {
      _log.warning('keeping the screen on: ${kindOf(error)}');
    }
  }

  Future<bool> _beforeSpeaking() async {
    _givingBack?.cancel();
    await _sound.endingCall;
    return _sound.take(SoundUse.voice);
  }

  void _afterSpeaking() {
    _givingBack?.cancel();
    _givingBack = _timers(
      _between,
      () => unawaited(_sound.release(SoundUse.voice)),
    );
  }

  void _onSound(SoundEvent event) {
    final reason = switch (event) {
      SoundEvent.lost || SoundEvent.lostBriefly => SpeechBreak.interrupted,
      SoundEvent.headphonesGone => SpeechBreak.headphonesGone,
      SoundEvent.back => null,
    };
    if (reason == null) return;
    if (!isSpeaking.value && _hearing == null && !_isInTalk) return;
    _breaks.add(reason);
    _hearing?.interrupt();
    unawaited(_box.stop());
  }
}
