import 'package:fc_client/fc_client.dart' show ChatFile, Live;
import 'package:flutter/foundation.dart' show immutable;

export 'package:fc_client/fc_client.dart' show ChatFile, Live;

/// Plays the recordings in chats, one at a time.
///
/// It pauses by itself when somebody speaks to the app, when the app speaks, for a
/// call or another app, and when the headphones go away. It goes on only when the
/// user says so: the phone may lie on a table with others around it by then.
abstract interface class Recordings {
  /// The one that is played or held. Null when there is none.
  Live<Playing?> get now;

  /// Plays [file] from [placeOf]. Another one is held where it is. Completes when
  /// it plays, or when something else was wanted in the meantime.
  ///
  /// Throws a [RecordingUnavailable], or the `Trouble` of a machine that does not
  /// give the file.
  Future<void> play(ChatFile file);

  Future<void> pause();

  /// Goes to [place], also in one that does not play.
  Future<void> seek(ChatFile file, Duration place);

  /// Where [file] is now. Moves while it plays, without [now] telling.
  Duration placeOf(ChatFile file);

  /// Null until the file was opened, if its message does not say it.
  Duration? lengthOf(ChatFile file);

  /// Ends what plays or is held. The places are remembered.
  Future<void> stop();
}

@immutable
final class Playing {
  const Playing(this.fileId, this.state);

  final String fileId;
  final PlayState state;

  @override
  bool operator ==(Object other) =>
      other is Playing && other.fileId == fileId && other.state == state;

  @override
  int get hashCode => Object.hash(fileId, state);
}

enum PlayState {
  /// The file is on its way.
  loading,
  playing,
  paused,

  /// It broke off, because the rest of the file is damaged. The next [Recordings.play]
  /// begins anew.
  broken,
}

/// How fast recordings are played, for all of them.
enum PlaySpeed {
  normal(1),
  faster(1.5),
  fastest(2);

  const PlaySpeed(this.factor);

  final double factor;

  /// The next one, and the first after the last.
  PlaySpeed get next => values[(index + 1) % values.length];
}

enum RecordingObstacle {
  /// Something else uses the sound of the phone, such as a call.
  busy,

  /// It is not a sound that this phone knows, or it is damaged.
  unknown,
}

final class RecordingUnavailable implements Exception {
  const RecordingUnavailable(this.obstacle);

  final RecordingObstacle obstacle;

  @override
  String toString() => 'RecordingUnavailable: ${obstacle.name}';
}
