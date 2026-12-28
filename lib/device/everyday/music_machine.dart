import 'dart:async';

import 'package:just_audio/just_audio.dart';

/// Plays one file or address. Everything about calls, headphones and other
/// apps is up to its user.
abstract interface class MusicMachine {
  /// Completes when the beginning can be played.
  Future<void> load(Uri source);

  /// Completes when it plays, not when it ends.
  Future<void> play();
  Future<void> pause();

  /// Emits once, when it has ended or broken off.
  Stream<void> get ended;

  Future<void> close();
}

/// A [MusicMachine] whose user can go to and fro in it.
abstract interface class RecordingMachine implements MusicMachine {
  /// Moves on while it plays.
  Duration get place;

  /// Null when the file does not say.
  Duration? get length;

  Future<void> seek(Duration place);

  /// 1 is the speed at which it was recorded. The voice keeps its pitch.
  Future<void> setSpeed(double factor);
}

/// just_audio. One player for one source, so that nothing holds a decoder
/// while there is no music.
final class PluginMusicMachine implements RecordingMachine {
  PluginMusicMachine();

  final AudioPlayer _player = AudioPlayer(
    handleInterruptions: false,
    handleAudioSessionActivation: false,
    // Or it would take over the settings of the voice.
    androidApplyAudioAttributes: false,
  );

  @override
  late final Stream<void> ended = _player.playbackEventStream
      .where(
        (event) =>
            event.processingState == ProcessingState.completed ||
            event.errorCode != null,
      )
      .map((_) {})
      .take(1)
      .asBroadcastStream();

  @override
  Future<void> load(Uri source) =>
      _player.setAudioSource(AudioSource.uri(source));

  @override
  Future<void> play() async {
    // The plugin completes at the end of the music.
    unawaited(_player.play().catchError((_) {}));
  }

  @override
  Future<void> pause() => _player.pause();

  @override
  Duration get place => _player.position;

  @override
  Duration? get length => _player.duration;

  @override
  Future<void> seek(Duration place) => _player.seek(place);

  @override
  Future<void> setSpeed(double factor) => _player.setSpeed(factor);

  @override
  Future<void> close() => _player.dispose();
}
