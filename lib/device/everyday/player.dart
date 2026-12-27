import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_native/fc_native.dart' as native;
import 'package:fc_phone/fc_phone.dart';
import 'package:just_audio/just_audio.dart'
    show PlayerException, PlayerInterruptedException;
import 'package:logging/logging.dart';

import '../../app/services/speech.dart';
import '../permissions/guard.dart';
import '../speech/phone_speech.dart';
import '../speech/sound.dart';
import '../speech/voice_box.dart';
import 'music_machine.dart';

final _log = Logger('phone.player');

/// Music, and the voice. The voice is the one the app itself speaks with, and
/// the music is silent while somebody speaks.
final class PhonePlayer implements Player {
  PhonePlayer({
    required this._speech,
    required this._sound,
    required this._device,
    this._create = PluginMusicMachine.new,
  }) {
    _subscriptions = [
      _sound.isTalking.changes.listen((_) => _look()),
      _sound.events.listen(_onSound),
    ];
  }

  final PhoneSpeech _speech;
  final SoundDesk _sound;
  final native.NativeDevice _device;
  final MusicMachine Function() _create;
  late final List<StreamSubscription<Object?>> _subscriptions;

  /// An address that never answers would keep everything after it waiting.
  static const Duration _patience = Duration(seconds: 30);

  final Mutex _mutex = Mutex();
  _Music? _music;

  @override
  Future<void> play(Uri source, {String? title, String? artist}) =>
      guard('play this', () {
        if (!const {'file', 'http', 'https'}.contains(source.scheme)) {
          throw const PhoneFailed('Only files and addresses of the web play.');
        }
        return _mutex.run(() => _play(source));
      });

  Future<void> _play(Uri source) async {
    await _end(_music);
    final music = _Music(_create());
    try {
      await music.machine.load(source).timeout(_patience);
    } on TimeoutException {
      await _close(music);
      throw const PhoneFailed('It could not be loaded in time.');
    } on PlayerException catch (error) {
      await _close(music);
      _log.warning('loading: ${error.code}');
      throw const PhoneFailed(
        'It cannot be played: it is not there, or it is no sound this phone '
        'knows.',
      );
    } on PlayerInterruptedException {
      await _close(music);
      throw const PhoneFailed('Something else was played instead.');
    } on Exception {
      await _close(music);
      rethrow;
    }
    _music = music;
    void onEnd() => unawaited(_mutex.run(() => _end(music)));
    music.ending = music.machine.ended.listen(
      (_) => onEnd(),
      onError: (Object error) {
        _log.warning('playing: ${error.runtimeType}');
        onEnd();
      },
    );
    if (!await _start(music)) {
      await _end(music);
      throw const PhoneUnavailable(
        Obstacle.busy,
        'Something else uses the sound of the phone, such as a call.',
      );
    }
  }

  @override
  Future<void> speak(String text, {String? language, CancelToken? cancel}) =>
      guard('read this aloud', () async {
        cancel?.throwIfCancelled();
        if (_speech.isHearing) {
          throw const PhoneUnavailable(
            Obstacle.busy,
            'The user is speaking to the app. Try again in a moment.',
          );
        }
        try {
          final end = await _speech.speak(
            text,
            language: language,
            cancel: cancel,
          );
          if (end == SpokenEnd.finished) return;
        } on SpeechUnavailable catch (error) {
          throw _unavailable(error.obstacle);
        }
        cancel?.throwIfCancelled();
        throw const PhoneUnavailable(
          Obstacle.dismissed,
          'It was stopped before the end, by the user or a call.',
        );
      });

  static PhoneUnavailable _unavailable(SpeechObstacle obstacle) =>
      switch (obstacle) {
        SpeechObstacle.busy => const PhoneUnavailable(
          Obstacle.busy,
          'Something else uses the sound of the phone, such as a call.',
        ),
        SpeechObstacle.notAllowed ||
        SpeechObstacle.unsupported ||
        SpeechObstacle.offline => const PhoneUnavailable(
          Obstacle.unsupported,
          'This phone has no voice for that language.',
        ),
      };

  /// Goes to the music of the app while there is some. Otherwise Android gives
  /// it to whatever app is playing, and iOS to nobody.
  @override
  Future<void> press(MediaKey key) =>
      guard('press this key', () => _mutex.run(() => _press(key)));

  Future<void> _press(MediaKey key) async {
    final music = _music;
    if (music == null) return _device.pressMediaKey(_keyOf(key));
    switch (key) {
      case MediaKey.play:
        await _resume(music);
      case MediaKey.pause:
        await _pause(music);
      case MediaKey.playPause:
        music.isWanted ? await _pause(music) : await _resume(music);
      case MediaKey.stop:
        await _end(music);
      case MediaKey.next || MediaKey.previous:
        throw const PhoneFailed('There is nothing before or after this.');
    }
  }

  static native.MediaKey _keyOf(MediaKey key) => switch (key) {
    MediaKey.play => native.MediaKey.play,
    MediaKey.pause => native.MediaKey.pause,
    MediaKey.playPause => native.MediaKey.playPause,
    MediaKey.next => native.MediaKey.next,
    MediaKey.previous => native.MediaKey.previous,
    MediaKey.stop => native.MediaKey.stop,
  };

  @override
  Future<double?> volume([double? value]) =>
      guard('read or change the volume', () => _device.volume(value));

  Future<void> close() async {
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    await _mutex.run(() => _end(_music));
  }

  Future<void> _resume(_Music music) async {
    if (await _start(music)) return;
    throw const PhoneUnavailable(
      Obstacle.busy,
      'Something else uses the sound of the phone, such as a call.',
    );
  }

  /// Plays as soon as nobody speaks. False when the system refuses.
  Future<bool> _start(_Music music) async {
    music
      ..isWanted = true
      ..isInterrupted = false;
    if (_sound.isTalking.value) return true;
    if (!await _sound.take(SoundUse.music)) {
      music.isWanted = false;
      await _sound.release(SoundUse.music);
      return false;
    }
    // Somebody may have begun to speak while the system was asked.
    if (!_sound.isTalking.value) await music.machine.play();
    return true;
  }

  Future<void> _pause(_Music music) async {
    music
      ..isWanted = false
      ..isInterrupted = false;
    await music.machine.pause();
    await _sound.release(SoundUse.music);
  }

  Future<void> _end(_Music? music) async {
    if (music == null || _music != music) return;
    _music = null;
    await _close(music);
    await _sound.release(SoundUse.music);
  }

  static Future<void> _close(_Music music) async {
    unawaited(music.ending?.cancel());
    try {
      await music.machine.close();
    } on Exception catch (error) {
      _log.warning('closing: ${error.runtimeType}');
    }
  }

  /// Somebody began or stopped to speak.
  void _look() => _later((music) async {
    if (!music.isWanted) return;
    if (_sound.isTalking.value) {
      await music.machine.pause();
    } else if (!await _start(music)) {
      _log.info('the music stays silent');
    }
  });

  void _onSound(SoundEvent event) => _later((music) async {
    switch (event) {
      case SoundEvent.lost || SoundEvent.lostBriefly:
        if (!music.isWanted) return;
        await music.machine.pause();
        music
          ..isWanted = false
          ..isInterrupted = true;
      case SoundEvent.back:
        if (music.isInterrupted) await _start(music);
      case SoundEvent.headphonesGone:
        if (music.isWanted) await _pause(music);
    }
  });

  void _later(Future<void> Function(_Music music) work) {
    if (_music == null) return;
    unawaited(
      _mutex.run(() async {
        final music = _music;
        if (music == null) return;
        try {
          await work(music);
        } on Exception catch (error) {
          _log.warning('the music: ${error.runtimeType}');
        }
      }),
    );
  }
}

final class _Music {
  _Music(this.machine);

  final MusicMachine machine;
  StreamSubscription<void>? ending;

  /// Whether it plays, or will when nobody speaks any more.
  bool isWanted = false;

  /// Whether a call or another app has paused it.
  bool isInterrupted = false;
}
