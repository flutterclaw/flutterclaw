// What plays, on the lock screen, in the control center, on headphones and on a
// watch. Generate with tool/gen_pigeon.sh.
import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'fc_native',
    dartOut: 'lib/src/playing.g.dart',
    kotlinOut: 'android/src/main/kotlin/ai/flutterclaw/fc_native/Playing.g.kt',
    kotlinOptions: KotlinOptions(
      package: 'ai.flutterclaw.fc_native',
      errorClassName: 'NativeError',
      includeErrorClass: false,
    ),
    swiftOut: 'ios/fc_native/Sources/fc_native/Playing.g.swift',
    swiftOptions: SwiftOptions(
      errorClassName: 'NativeError',
      includeErrorClass: false,
    ),
  ),
)
/// Shows what the app plays. The sound itself is played elsewhere.
@HostApi()
abstract class PlayingHostApi {
  /// What the user wants, while somebody listens.
  Stream<PlayingEvent> events();

  /// Shows [now], or changes what is shown. On Android the app goes on in the
  /// background from here on until [hide], if the system allows it.
  void show(PlayingNow now);

  /// Takes everything away again. No event follows.
  void hide();
}

class PlayingNow {
  PlayingNow({
    required this.title,
    required this.artist,
    required this.picturePath,
    required this.lengthMillis,
    required this.placeMillis,
    required this.speed,
    required this.isPlaying,
    required this.labels,
  });

  String title;
  String? artist;

  /// A file with sound. The picture in it is shown, if there is one.
  String? picturePath;

  /// Null when it is not known, such as of a radio station.
  int? lengthMillis;
  int placeMillis;

  /// How fast the place moves now. 0 also while it waits for the network.
  double speed;

  /// Whether it plays or will by itself. Then the user is offered to pause it.
  bool isPlaying;

  PlayingLabels labels;
}

/// What the controls are called. iOS has names of its own.
class PlayingLabels {
  PlayingLabels({
    required this.topic,
    required this.play,
    required this.pause,
    required this.stop,
    required this.back,
    required this.forward,
    required this.backSeconds,
    required this.forwardSeconds,
  });

  /// Of the notification, in the settings of Android.
  String topic;
  String play;
  String pause;
  String stop;
  String back;
  String forward;

  /// How far [back] and [forward] go. iOS draws the number.
  int backSeconds;
  int forwardSeconds;
}

enum PlayingControl { play, pause, toggle, stop, back, forward }

sealed class PlayingEvent {}

class PlayingPressed extends PlayingEvent {
  PlayingPressed(this.control);

  PlayingControl control;
}

class PlayingMoved extends PlayingEvent {
  PlayingMoved(this.placeMillis);

  /// From the start.
  int placeMillis;
}
