import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart' show troubleOf;
import '../../app/services/app_services.dart';
import '../../app/services/recordings.dart';
import '../../app/state/preferences.dart';
import '../../words/words.dart';

/// The recordings of one open chat.
final class ChatSounds extends ChangeNotifier {
  ChatSounds(this._page, WidgetRef ref)
    : _player = ref.read(recordingsProvider),
      _speed = ref.read(preferencesProvider).playSpeed {
    _changes = [
      _player.now.changes.listen((_) => _onChange()),
      _speed.changes.listen((_) => notifyListeners()),
    ];
  }

  final BuildContext _page;
  final Recordings _player;
  final Preference<PlaySpeed> _speed;
  late final List<StreamSubscription<Object?>> _changes;

  /// What of this chat was played. Another chat may have begun something since.
  final Set<String> _own = {};

  /// Null for anything but a recording.
  FcSound? of(ChatFile file) =>
      file.mimeType.startsWith('audio/') ? _ChatSound(this, file) : null;

  void _onChange() {
    notifyListeners();
    if (_player.now.value case Playing(:final fileId, state: PlayState.broken)
        when _own.contains(fileId) && _page.mounted) {
      _say(_page.words.chatSoundUnknown);
    }
  }

  /// The file of this chat that plays or is held.
  String? get playing => switch (_player.now.value?.fileId) {
    final id? when _own.contains(id) => id,
    _ => null,
  };

  /// The user has gone somewhere else, or what plays has gone.
  void leave() {
    if (playing != null) unawaited(_player.stop());
  }

  Future<void> _play(ChatFile file) async {
    _own.add(file.id);
    try {
      await _player.play(file);
    } on RecordingUnavailable catch (error) {
      if (!_page.mounted) return;
      _say(switch (error.obstacle) {
        RecordingObstacle.busy => _page.words.chatSoundBusy,
        RecordingObstacle.unknown => _page.words.chatSoundUnknown,
      });
    } on Exception catch (error, trace) {
      final trouble = troubleOf(error, trace);
      if (_page.mounted) _say(_page.words.trouble(trouble));
    }
  }

  void _say(String problem) {
    FcHaptics.failed();
    showFcNotice(_page, problem);
  }

  @override
  void dispose() {
    for (final change in _changes) {
      unawaited(change.cancel());
    }
    leave();
    super.dispose();
  }
}

/// Equal to another one of the same file, so that a line that is built again goes on.
@immutable
final class _ChatSound implements FcSound {
  const _ChatSound(this._all, this._file);

  final ChatSounds _all;
  final ChatFile _file;

  Recordings get _player => _all._player;

  @override
  void addListener(VoidCallback listener) => _all.addListener(listener);

  @override
  void removeListener(VoidCallback listener) => _all.removeListener(listener);

  @override
  FcSoundState get state => switch (_player.now.value) {
    Playing(:final fileId, :final state) when fileId == _file.id =>
      switch (state) {
        PlayState.loading => FcSoundState.loading,
        PlayState.playing => FcSoundState.playing,
        PlayState.paused || PlayState.broken => FcSoundState.still,
      },
    _ => FcSoundState.still,
  };

  @override
  Duration get place => _player.placeOf(_file);

  @override
  Duration? get length => _player.lengthOf(_file);

  @override
  double get speed => _all._speed.value.factor;

  @override
  void play() => unawaited(_all._play(_file));

  @override
  void pause() => unawaited(_player.pause());

  @override
  void seek(Duration place) => unawaited(_player.seek(_file, place));

  @override
  void turnSpeed() => _all._speed.value = _all._speed.value.next;

  @override
  bool operator ==(Object other) =>
      other is _ChatSound && other._all == _all && other._file.id == _file.id;

  @override
  int get hashCode => Object.hash(_all, _file.id);
}
