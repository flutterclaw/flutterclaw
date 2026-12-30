import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:just_audio/just_audio.dart';

/// Plays one file or address. Everything about calls, headphones and other
/// apps is up to its user.
abstract interface class MusicMachine {
  /// Completes when the beginning can be played.
  Future<void> load(Uri source);

  /// Completes when it plays, not when it ends.
  Future<void> play();
  Future<void> pause();

  /// Between 0 and 1, where 1 is as loud as the phone is set.
  Future<void> setVolume(double level);

  /// Emits once, when it has ended, or an error when it has broken off.
  Stream<void> get ended;

  /// Whether it waits for the network, though it plays.
  bool get isWaiting;

  /// Emits when [isWaiting] or the length has changed.
  Stream<void> get changes;

  Future<void> close();
}

/// A [MusicMachine] whose user can go to and fro in it.
abstract interface class RecordingMachine implements MusicMachine {
  /// Moves on while it plays.
  Duration get place;

  /// Null when the file does not say.
  Duration? get length;

  /// Completes when [place] is the new one, not when the sound of it is there.
  Future<void> seek(Duration place);

  /// 1 is the speed at which it was recorded. The voice keeps its pitch.
  Future<void> setSpeed(double factor);
}

/// What the player of the system may load for [address]: only the one thing that
/// stands there, unless it is a list on the web, whose entries were looked at
/// before. A list in a file could name any address, in the network at home too, and
/// the player would ask there without a question to anybody. An agent can write
/// such a file, and other people can send one as a voice message.
///
/// Throws a [PlayerException] when a file is a list.
@visibleForTesting
Future<AudioSource> soundAt(Uri address) async {
  final name = address.path.toLowerCase();
  if (!address.isScheme('file')) {
    // The plugin would take the end of a fragment for the kind as well.
    return name.endsWith('.m3u8')
        ? HlsAudioSource(address)
        : ProgressiveAudioSource(address);
  }
  if (_listNames.hasMatch(name) || await _isList(File.fromUri(address))) {
    throw PlayerException(0, 'A list and no sound', null);
  }
  return ProgressiveAudioSource(address);
}

final RegExp _listNames = RegExp(r'\.(?:m3u8?|mpd|pls)$');

/// The system knows a list by its first line, whatever the file is called.
Future<bool> _isList(File file) async {
  final RandomAccessFile open;
  try {
    open = await file.open();
  } on FileSystemException {
    // The player says that it is not there.
    return false;
  }
  try {
    final start = String.fromCharCodes(await open.read(256));
    return start.contains('#EXTM3U');
  } finally {
    await open.close();
  }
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
      // Not while the player is still telling it: who closes it at once gets a
      // StateError from the plugin, and the player stays half closed.
      .asyncMap((event) async {
        if (event.errorCode case final code?) {
          throw PlayerException(code, event.errorMessage, null);
        }
      })
      .take(1)
      .asBroadcastStream();

  @override
  bool get isWaiting => _waits(_player.processingState);

  static bool _waits(ProcessingState state) =>
      state == ProcessingState.loading || state == ProcessingState.buffering;

  @override
  late final Stream<void> changes = _player.playbackEventStream
      .map((event) => (_waits(event.processingState), event.duration))
      .distinct();

  @override
  Future<void> load(Uri source) async =>
      _player.setAudioSource(await soundAt(source));

  @override
  Future<void> play() async {
    // The plugin completes at the end of the music.
    unawaited(_player.play().catchError((_) {}));
  }

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> setVolume(double level) => _player.setVolume(level);

  @override
  Duration get place => _player.position;

  @override
  Duration? get length => _player.duration;

  @override
  Future<void> seek(Duration place) async {
    // The plugin completes when it can play from there: on a slow network late,
    // and on Android never when that is the end or the network breaks off.
    unawaited(_player.seek(place).catchError((_) {}));
  }

  @override
  Future<void> setSpeed(double factor) => _player.setSpeed(factor);

  @override
  Future<void> close() => _player.dispose();
}
