import 'dart:async';

import 'package:fc_native/fc_native.dart' hide MediaKey;
import 'package:fc_phone/fc_phone.dart' show MediaKey;

/// What plays, as the player knows it.
typedef Playing = ({
  Uri source,
  String? title,
  String? artist,
  Duration place,
  Duration? length,

  /// Whether it plays, or will by itself.
  bool isWanted,

  /// Whether it moves on right now.
  bool isHeard,
});

/// What the user wants from what plays.
sealed class BoardWish {
  const BoardWish();
}

final class PressWish extends BoardWish {
  const PressWish(this.key);

  final MediaKey key;
}

final class MoveWish extends BoardWish {
  const MoveWish(this.by);

  final Duration by;
}

final class PlaceWish extends BoardWish {
  const PlaceWish(this.place);

  final Duration place;
}

/// The names of the controls, in the language of the user.
typedef BoardWords = ({
  String topic,
  String play,
  String pause,
  String stop,
  String back,
  String forward,
});

/// The controls on the lock screen, in the control center, on headphones and on
/// a watch, for what an agent plays. Nothing is there while nothing plays.
final class PlayingBoard {
  PlayingBoard(
    this._native, {
    required this._showsContent,
    required this._words,
    this._timer = Timer.new,
  });

  final NativePlaying _native;

  /// Whether a locked phone may show what this is.
  final bool Function() _showsContent;
  final BoardWords Function() _words;
  final Timer Function(Duration duration, void Function() onEnd) _timer;

  /// How far one press goes. As podcasts do it: back to hear it again, forward
  /// over what is not of interest.
  static const Duration back = Duration(seconds: 15);
  static const Duration forward = Duration(seconds: 30);

  /// After a longer pause nobody waits for it, and the app need not stay for it.
  static const Duration patience = Duration(minutes: 10);

  Timer? _leaving;
  bool _isShown = false;
  bool get isShown => _isShown;

  /// Whether it went away during the pause that still lasts.
  bool _hasLeft = false;

  late final Stream<BoardWish> wishes = _native.events.map(_wishOf);

  void show(Playing playing) {
    if (playing.isWanted) {
      _leaving?.cancel();
      _leaving = null;
      _hasLeft = false;
    } else {
      if (_hasLeft) return;
      _leaving ??= _timer(patience, () {
        clear();
        _hasLeft = true;
      });
    }
    _isShown = true;
    unawaited(_native.show(_now(playing)));
  }

  void clear() {
    _leaving?.cancel();
    _leaving = null;
    _hasLeft = false;
    if (!_isShown) return;
    _isShown = false;
    unawaited(_native.hide());
  }

  void close() => clear();

  PlayingNow _now(Playing playing) {
    final isOpen = _showsContent();
    final words = _words();
    return PlayingNow(
      title: isOpen ? playing.title ?? _nameOf(playing.source) : 'FlutterClaw',
      artist: isOpen ? playing.artist : null,
      picturePath: isOpen && playing.source.isScheme('file')
          ? playing.source.toFilePath()
          : null,
      lengthMillis: playing.length?.inMilliseconds,
      placeMillis: playing.place.inMilliseconds,
      speed: playing.isHeard ? 1 : 0,
      isPlaying: playing.isWanted,
      labels: PlayingLabels(
        topic: words.topic,
        play: words.play,
        pause: words.pause,
        stop: words.stop,
        back: words.back,
        forward: words.forward,
        backSeconds: back.inSeconds,
        forwardSeconds: forward.inSeconds,
      ),
    );
  }

  /// An address of the web says more by its site than by its last part.
  static String _nameOf(Uri source) => source.isScheme('file')
      ? source.pathSegments.lastOrNull ?? 'FlutterClaw'
      : source.host;

  static BoardWish _wishOf(PlayingEvent event) => switch (event) {
    PlayingMoved(:final placeMillis) => PlaceWish(
      Duration(milliseconds: placeMillis),
    ),
    PlayingPressed(:final control) => switch (control) {
      PlayingControl.play => const PressWish(MediaKey.play),
      PlayingControl.pause => const PressWish(MediaKey.pause),
      PlayingControl.toggle => const PressWish(MediaKey.playPause),
      PlayingControl.stop => const PressWish(MediaKey.stop),
      PlayingControl.back => MoveWish(-back),
      PlayingControl.forward => const MoveWish(forward),
    },
  };
}
