import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_native/fc_native.dart' as native;
import 'package:fc_phone/fc_phone.dart';
import 'package:just_audio/just_audio.dart'
    show PlayerException, PlayerInterruptedException;
import 'package:logging/logging.dart';

import '../../app/services/speech.dart';
import '../error_kind.dart';
import '../permissions/guard.dart';
import '../speech/phone_speech.dart';
import '../speech/sound.dart';
import '../speech/voice_box.dart';
import 'music_machine.dart';
import 'playing_board.dart';

final _log = Logger('phone.player');

/// Music, and the voice. The voice is the one the app itself speaks with, and
/// the music is silent while somebody speaks.
final class PhonePlayer implements Player {
  PhonePlayer({
    required this._speech,
    required this._sound,
    required this._device,
    required this._board,
    this._create = PluginMusicMachine.new,
  }) {
    _subscriptions = [
      _sound.isTalking.changes.listen((_) => _look()),
      _sound.events.listen(_onSound),
      _board.wishes.listen(_onWish),
    ];
  }

  final PhoneSpeech _speech;
  final SoundDesk _sound;
  final native.NativeDevice _device;
  final PlayingBoard _board;
  final MusicMachine Function() _create;
  late final List<StreamSubscription<Object?>> _subscriptions;

  /// An address that never answers would keep everything after it waiting.
  static const Duration _patience = Duration(seconds: 30);

  final Mutex _mutex = Mutex();
  _Music? _music;
  double _ownVolume = 1;

  /// The sound that is on its way. Nobody waits in the queue behind it: what
  /// comes later completes this with the reason, and it is given up at once.
  _Coming? _coming;

  @override
  Future<void> play(Uri source, {String? title, String? artist}) =>
      guard('play this', () {
        if (!const {'file', 'http', 'https'}.contains(source.scheme)) {
          throw const PhoneFailed('Only files and addresses of the web play.');
        }
        _giveUp('Something else was played instead.');
        final coming = _coming = _Coming(source, title: title, artist: artist);
        return _change(
          () => _play(coming).whenComplete(() async {
            if (_coming == coming) _coming = null;
            // It was kept for this one.
            if (_music == null && _coming == null) {
              await _sound.release(SoundUse.music);
            }
          }),
        );
      });

  void _giveUp(String reason) {
    _coming?.givenUp.completeError(PhoneFailed(reason));
    _coming = null;
  }

  /// Everything that touches the music, one after the other. What came of it is
  /// then on the lock screen, whoever wanted it.
  Future<T> _change<T>(Future<T> Function() work) => _mutex.run(() async {
    try {
      return await work();
    } finally {
      _show();
    }
  });

  void _show() {
    final music = _music;
    if (music == null) return _showComing();
    final machine = music.machine;
    _board.show((
      source: music.source,
      title: music.title,
      artist: music.artist,
      place: machine is RecordingMachine ? machine.place : Duration.zero,
      length: machine is RecordingMachine ? machine.length : null,
      isWanted: music.isWanted,
      isHeard: music.isWanted && !_sound.isTalking.value && !machine.isWaiting,
    ));
  }

  /// Between one sound and the next the controls stay: Android would not let a
  /// service begin again while the user is elsewhere.
  void _showComing() {
    final coming = _coming;
    if (coming == null || !_board.isShown) return _board.clear();
    _board.show((
      source: coming.source,
      title: coming.title,
      artist: coming.artist,
      place: Duration.zero,
      length: null,
      isWanted: true,
      isHeard: false,
    ));
  }

  Future<void> _play(_Coming coming) async {
    // Without giving the sound back, or another app would go on until this one
    // is loaded.
    if (_music case final before?) {
      _music = null;
      await _close(before);
    }
    // Given up before it was its turn.
    if (coming.givenUp.isCompleted) await coming.givenUp.future;
    _show();
    final music = _Music(
      _create(),
      coming.source,
      title: coming.title,
      artist: coming.artist,
    );
    try {
      await Future.any([
        music.machine.load(coming.source).timeout(_patience),
        coming.givenUp.future,
      ]);
    } on PhoneFailed {
      unawaited(_close(music));
      rethrow;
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
    if (_ownVolume != 1) await music.machine.setVolume(_ownVolume);
    // From here on it can be stopped in good order.
    if (_coming == coming) _coming = null;
    _music = music;
    void onEnd() => unawaited(_change(() => _end(music)));
    music.ending = music.machine.ended.listen(
      (_) => onEnd(),
      onError: (Object error) {
        _log.warning('playing: ${kindOf(error)}');
        onEnd();
      },
    );
    music.changing = music.machine.changes.listen((_) => _show());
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
  Future<void> press(MediaKey key) => guard('press this key', () {
    if (_coming == null || key == MediaKey.play) {
      return _change(() => _press(key));
    }
    if (key == MediaKey.next || key == MediaKey.previous) throw _noOther;
    _giveUp('It was stopped before it began.');
    return _change(() => _end(_music));
  });

  @override
  Future<void> seek(Duration place) => guard(
    'move in this',
    () => _change(() async {
      final machine = _music?.machine;
      if (machine is! RecordingMachine) {
        throw const PhoneFailed(
          'Nothing that FlutterClaw started is playing. The sound of another '
          'app cannot be moved from here.',
        );
      }
      await machine.seek(place);
    }),
  );

  @override
  Future<SoundNow?> now() => guard('see what plays', () async {
    final music = _music;
    if (music == null) {
      final coming = _coming;
      return coming == null
          ? null
          : SoundNow(isPlaying: false, isLoading: true, title: coming.title);
    }
    final machine = music.machine;
    return SoundNow(
      isPlaying: music.isWanted,
      title: music.title,
      place: machine is RecordingMachine ? machine.place : Duration.zero,
      length: machine is RecordingMachine ? machine.length : null,
    );
  });

  static const PhoneFailed _noOther = PhoneFailed(
    'There is nothing before or after this.',
  );

  Future<void> _press(MediaKey key) async {
    final music = _music;
    if (music == null) return _pressElsewhere(key);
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
        throw _noOther;
    }
  }

  Future<void> _pressElsewhere(MediaKey key) async {
    try {
      await _device.pressMediaKey(_keyOf(key));
    } on native.NativeException catch (error) {
      if (error.code != native.NativeErrorCode.unsupported) rethrow;
      throw const PhoneUnavailable(
        Obstacle.unsupported,
        'Nothing that FlutterClaw started is playing, and this phone does not '
        'let one app control the sound of another.',
      );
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

  @override
  Future<double> ownVolume([double? value]) => guard(
    'read or change the volume',
    () => _change(() async {
      if (value != null) {
        _ownVolume = value.clamp(0, 1);
        await _music?.machine.setVolume(_ownVolume);
      }
      return _ownVolume;
    }),
  );

  Future<void> close() async {
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    _giveUp('The app was closed.');
    await _change(() => _end(_music));
    _board.close();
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
    unawaited(music.changing?.cancel());
    try {
      await music.machine.close();
    } on Exception catch (error) {
      _log.warning('closing: ${kindOf(error)}');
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

  /// The user pressed something on the lock screen, on headphones or a watch.
  void _onWish(BoardWish wish) {
    if (_coming == null) return _later((music) => _follow(wish, music));
    // It plays by itself as soon as it can.
    if (wish case PressWish(:final key) when key != MediaKey.play) {
      unawaited(
        press(key).onError<Exception>((error, _) {
          _log.warning('the music: ${kindOf(error)}');
        }),
      );
    }
  }

  Future<void> _follow(BoardWish wish, _Music music) async {
    switch (wish) {
      case PressWish(:final key):
        await _press(key);
      case MoveWish(:final by):
        if (music.machine case final RecordingMachine machine) {
          await machine.seek(_within(machine, machine.place + by));
        }
      case PlaceWish(:final place):
        if (music.machine case final RecordingMachine machine) {
          await machine.seek(_within(machine, place));
        }
    }
  }

  static Duration _within(RecordingMachine machine, Duration place) {
    final length = machine.length;
    if (place.isNegative) return Duration.zero;
    return length != null && place > length ? length : place;
  }

  void _later(Future<void> Function(_Music music) work) {
    if (_music == null) return;
    unawaited(
      _change(() async {
        final music = _music;
        if (music == null) return;
        try {
          await work(music);
        } on Exception catch (error) {
          _log.warning('the music: ${kindOf(error)}');
        }
      }),
    );
  }
}

/// What was asked for and is not loaded yet.
final class _Coming {
  _Coming(this.source, {this.title, this.artist}) {
    givenUp.future.ignore();
  }

  final Uri source;
  final String? title;
  final String? artist;
  final Completer<Never> givenUp = Completer();
}

final class _Music {
  _Music(this.machine, this.source, {this.title, this.artist});

  final MusicMachine machine;
  final Uri source;
  final String? title;
  final String? artist;
  StreamSubscription<void>? ending;
  StreamSubscription<void>? changing;

  /// Whether it plays, or will when nobody speaks any more.
  bool isWanted = false;

  /// Whether a call or another app has paused it.
  bool isInterrupted = false;
}
