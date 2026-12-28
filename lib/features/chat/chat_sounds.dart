import 'dart:async';

import 'package:fc_client/fc_client.dart' show Trouble;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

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
      _player.now.changes.listen((_) => notifyListeners()),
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

  /// The user has gone somewhere else.
  void leave() {
    if (_own.contains(_player.now.value?.fileId)) unawaited(_player.stop());
  }

  Future<void> _play(ChatFile file) async {
    _own.add(file.id);
    try {
      await _player.play(file);
    } on RecordingUnavailable catch (error) {
      if (!_page.mounted) return;
      FcHaptics.failed();
      showFcNotice(_page, switch (error.obstacle) {
        RecordingObstacle.busy => _page.words.chatSoundBusy,
        RecordingObstacle.unknown => _page.words.chatSoundUnknown,
      });
    } on Trouble catch (trouble) {
      if (!_page.mounted) return;
      FcHaptics.failed();
      showFcNotice(_page, _page.words.trouble(trouble));
    }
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
        PlayState.paused => FcSoundState.still,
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
