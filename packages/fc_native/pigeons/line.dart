// The microphone and the loudspeaker for a live call with an agent, and the
// microphone alone for TinyASR. Generate with
// tool/gen_pigeon.sh.
import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'fc_native',
    dartOut: 'lib/src/line.g.dart',
    kotlinOut: 'android/src/main/kotlin/ai/flutterclaw/fc_native/Line.g.kt',
    kotlinOptions: KotlinOptions(
      package: 'ai.flutterclaw.fc_native',
      errorClassName: 'NativeError',
      includeErrorClass: false,
    ),
    swiftOut: 'ios/fc_native/Sources/fc_native/Line.g.swift',
    swiftOptions: SwiftOptions(
      errorClassName: 'NativeError',
      includeErrorClass: false,
    ),
  ),
)
/// Sound is given as samples of 16 bits, little endian, for one ear.
@HostApi()
abstract class LineHostApi {
  /// About the call, while somebody listens.
  Stream<LineEvent> events();

  /// Turns the microphone on, after asking for it if that never happened, and gets
  /// ready to play. What is played is taken out of what the microphone hears. Fails
  /// with `permission` when the user does not allow it, with `background` when it
  /// cannot be asked for now, and with `failed` when something else holds the
  /// microphone. A call that is open already ends.
  ///
  /// Without [isCall] only the microphone is needed: nothing is played, the sound
  /// goes the way it went before, and what is heard is not made for the ears of
  /// somebody else.
  @async
  void start(bool isCall);

  /// Plays [pcm], 24000 samples per second, after everything given before.
  void play(Uint8List pcm);

  /// Silence at once. What was given before is not played.
  void hush();

  /// Whether what the microphone hears is thrown away here.
  void setMuted(bool isMuted);

  /// Turns everything off. No event follows.
  void stop();
}

sealed class LineEvent {}

/// What the microphone heard, 16000 samples per second, some tens of times in
/// every one of them.
class LineHeard extends LineEvent {
  LineHeard(this.pcm);

  Uint8List pcm;
}

/// Everything given to be played was heard, or hushed.
class LineQuiet extends LineEvent {
  LineQuiet();
}

/// The microphone or the loudspeaker does not work any more. Both are off.
class LineBroken extends LineEvent {
  LineBroken(this.message);

  /// For the log.
  String message;
}
