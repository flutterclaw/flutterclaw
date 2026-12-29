import 'dart:async';
import 'dart:io';

import 'package:fc_client/fc_client.dart'
    show LiveValue, LocalFile, Trouble, TroubleKind;
import 'package:fc_core/fc_core.dart';
import 'package:just_audio/just_audio.dart'
    show PlayerException, PlayerInterruptedException;
import 'package:logging/logging.dart';

import '../../app/services/recordings.dart';
import '../../local/node/trouble_of.dart' show isStorageFull, storageFull;
import '../camera/temp_files.dart';
import '../error_kind.dart';
import '../everyday/music_machine.dart';
import '../outside/handed_files.dart';
import 'sound.dart';

final _log = Logger('phone.recordings');

/// The recordings of chats through the player of the system. Opens nothing before
/// the first one is played, and closes it at its end.
final class PhoneRecordings implements Recordings {
  /// [silence] ends what the app hears or reads aloud. [playable] turns the path
  /// of a file into one that the player of the system opens, or null.
  PhoneRecordings({
    required this._sound,
    required this._files,
    required this._speed,
    required this._silence,
    required this._playable,
    this._create = PluginMusicMachine.new,
  }) {
    _subscriptions = [
      _sound.hasVoice.changes.listen((_) {
        if (_sound.hasVoice.value) _hush();
      }),
      _sound.events.listen((event) {
        if (event != SoundEvent.back) _hush();
      }),
      _speed.changes.listen((_) => unawaited(_mutex.run(_applySpeed))),
    ];
  }

  final SoundDesk _sound;
  final TemporaryFiles _files;
  final Live<PlaySpeed> _speed;
  final Future<void> Function() _silence;
  final Future<String?> Function(String path) _playable;
  final RecordingMachine Function() _create;
  late final List<StreamSubscription<Object?>> _subscriptions;

  /// A decoder that hangs would keep every other recording waiting.
  static const Duration _patience = Duration(seconds: 15);

  /// Longer than any recording, for one that does not say how long it is.
  static const Duration _unknown = Duration(days: 1);

  final LiveValue<Playing?> _now = LiveValue(null);
  final Mutex _mutex = Mutex();
  final Map<String, Duration> _places = {};
  final Map<String, Duration> _lengths = {};

  /// Copies that the system can open, by the id of the file.
  final Map<String, String> _copies = {};
  _Track? _track;

  /// Counts what the user wants. Work for an older wish ends without an effect.
  int _wish = 0;

  @override
  Live<Playing?> get now => _now;

  @override
  Duration placeOf(ChatFile file) => switch (_track) {
    final track? when track.file.id == file.id =>
      track.aim ?? track.machine.place,
    _ => _places[file.id] ?? Duration.zero,
  };

  @override
  Duration? lengthOf(ChatFile file) => _lengths[file.id] ?? file.duration;

  @override
  Future<void> play(ChatFile file) async {
    final wish = ++_wish;
    if (_sound.isInTalk.value) {
      throw const RecordingUnavailable(RecordingObstacle.busy);
    }
    final isOpen = _track?.file.id == file.id;
    if (!isOpen) {
      _now.value = Playing(file.id, PlayState.loading);
      unawaited(_mutex.run(_close));
    }
    try {
      await _silence();
      final path = isOpen ? null : await _pathOf(file, () => wish == _wish);
      await _mutex.run(() => _start(file, path, wish));
    } on Object catch (error) {
      // Nobody wants to hear about what was given up.
      if (wish != _wish) return;
      _now.value = null;
      if (isStorageFull(error)) throw storageFull(null);
      rethrow;
    }
  }

  Future<void> _start(ChatFile file, String? path, int wish) async {
    if (wish != _wish) return;
    // It may have ended since the user pressed the button.
    if (_track?.file.id != file.id) {
      final source = path ?? await _pathOf(file, () => wish == _wish);
      if (source == null) return;
      await _open(file, source);
      if (wish != _wish) return;
    }
    final track = _track!;
    if (!await _sound.take(SoundUse.recording)) {
      await _close();
      throw const RecordingUnavailable(RecordingObstacle.busy);
    }
    // Whoever wants something else now is next, and gives the sound back.
    if (wish != _wish) return;
    await _applySpeed();
    await track.machine.play();
    if (wish == _wish) _now.value = Playing(file.id, PlayState.playing);
  }

  Future<void> _open(ChatFile file, String path) async {
    final machine = _create();
    try {
      await machine.load(Uri.file(path)).timeout(_patience);
      // At its end there is nothing left to hear.
      if (_places[file.id] case final place?
          when place < (machine.length ?? _unknown)) {
        await machine.seek(place);
      }
    } on Exception catch (error) {
      unawaited(_dispose(machine));
      if (error is! PlayerException &&
          error is! PlayerInterruptedException &&
          error is! TimeoutException) {
        rethrow;
      }
      _log.warning('opening: ${kindOf(error)}');
      throw const RecordingUnavailable(RecordingObstacle.unknown);
    }
    if (machine.length case final length?) _lengths[file.id] = length;
    final track = _track = _Track(file, machine);
    track.ending = machine.ended.listen(
      (_) => _onEnd(track, null),
      onError: (Object error) {
        _log.warning('playing: ${kindOf(error)}');
        _onEnd(track, Playing(file.id, PlayState.broken));
      },
    );
  }

  /// Null when nobody wants it any more.
  Future<String?> _pathOf(ChatFile file, bool Function() isWanted) async {
    if (_copies[file.id] case final path? when File(path).existsSync()) {
      return path;
    }
    final String original;
    if (file is LocalFile) {
      original = file.path;
      // The player says of a file that is gone only that it is none.
      if (!File(original).existsSync()) {
        throw const Trouble(TroubleKind.notFound);
      }
    } else {
      original = await _files.reserve(plainName(file.name));
      final sink = File(original).openWrite();
      try {
        await for (final piece in file.open()) {
          if (!isWanted()) break;
          sink.add(piece);
        }
        // Says only now whether everything could be written.
        await sink.close();
      } on Object {
        await sink.close().then((_) {}, onError: (_) {});
        await discard(original);
        rethrow;
      }
      if (!isWanted()) {
        await discard(original);
        return null;
      }
    }
    final path = await _playable(original);
    if (path != original && file is! LocalFile) await discard(original);
    if (path == null) {
      throw const RecordingUnavailable(RecordingObstacle.unknown);
    }
    if (path == original && file is LocalFile) return path;
    return _copies[file.id] = path == original
        ? path
        : await _files.adopt(path, path.split('/').last);
  }

  @override
  Future<void> pause() {
    _wish++;
    final track = _track;
    _now.value = track == null
        ? null
        : Playing(track.file.id, PlayState.paused);
    return _mutex.run(() async {
      final track = _track;
      if (track == null) return;
      await track.machine.pause();
      await _sound.release(SoundUse.recording);
    });
  }

  void _hush() {
    if (_now.value case Playing(
      state: PlayState.loading || PlayState.playing,
    )) {
      unawaited(pause());
    }
  }

  @override
  Future<void> seek(ChatFile file, Duration place) {
    final track = _track;
    if (track == null || track.file.id != file.id) {
      _places[file.id] = place;
      return Future.value();
    }
    track.aim = place;
    return _mutex.run(() async {
      if (_track != track || track.aim != place) return;
      await track.machine.seek(place);
      if (track.aim == place) track.aim = null;
    });
  }

  Future<void> _applySpeed() async =>
      _track?.machine.setSpeed(_speed.value.factor);

  void _onEnd(_Track track, Playing? last) {
    if (_track != track) return;
    unawaited(track.ending?.cancel());
    // Whoever hears of the end asks for the place at once.
    track.aim = Duration.zero;
    // The user has gone on to another one, and this one is about to be closed.
    if (_now.value?.fileId != track.file.id) return;
    _wish++;
    _now.value = last;
    unawaited(
      _mutex.run(() async {
        if (_track != track) return;
        await _close();
        _places.remove(track.file.id);
      }),
    );
  }

  @override
  Future<void> stop() {
    _wish++;
    _now.value = null;
    return _mutex.run(_close);
  }

  Future<void> close() async {
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    await stop();
    _now.close();
  }

  Future<void> _close() async {
    final track = _track;
    if (track != null) {
      _places[track.file.id] = placeOf(track.file);
      _track = null;
      unawaited(track.ending?.cancel());
      await _dispose(track.machine);
    }
    await _sound.release(SoundUse.recording);
  }

  static Future<void> _dispose(RecordingMachine machine) async {
    try {
      await machine.close();
    } on Exception catch (error) {
      _log.warning('closing: ${kindOf(error)}');
    }
  }
}

final class _Track {
  _Track(this.file, this.machine);

  final ChatFile file;
  final RecordingMachine machine;
  StreamSubscription<void>? ending;

  /// Where the user wants to be, until the player is there.
  Duration? aim;
}
