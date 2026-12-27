// The voice of the phone. Generate with tool/gen_pigeon.sh.
import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'fc_native',
    dartOut: 'lib/src/voice.g.dart',
    kotlinOut: 'android/src/main/kotlin/ai/flutterclaw/fc_native/Voice.g.kt',
    kotlinOptions: KotlinOptions(
      package: 'ai.flutterclaw.fc_native',
      errorClassName: 'NativeError',
      includeErrorClass: false,
    ),
    swiftOut: 'ios/fc_native/Sources/fc_native/Voice.g.swift',
    swiftOptions: SwiftOptions(
      errorClassName: 'NativeError',
      includeErrorClass: false,
    ),
  ),
)
/// Steps that both systems know.
enum NativeVoiceQuality { normal, high, best }

class NativeVoice {
  NativeVoice({
    required this.id,
    required this.name,
    required this.language,
    required this.quality,
    required this.needsNetwork,
  });

  String id;

  /// For people. Null on Android, where voices only have a technical [id].
  String? name;

  /// Such as `de-DE`.
  String language;
  NativeVoiceQuality quality;

  /// Android only. The others are on the phone.
  bool needsNetwork;
}

class NativeSentence {
  NativeSentence({
    required this.id,
    required this.text,
    required this.voiceId,
    required this.language,
    required this.speed,
  });

  /// Names it in the events. Never the same one twice.
  String id;
  String text;

  /// Null, or one that was removed since, is the voice of the system for
  /// [language].
  String? voiceId;

  /// One of [NativeVoice.language].
  String language;

  /// As a factor: 1 is the normal speed of the voice.
  double speed;
}

@HostApi()
abstract class VoiceHostApi {
  /// About the sentences given while somebody listens.
  Stream<VoiceEvent> events();

  /// What can be used now, without the voices the user would have to install first
  /// and without personal ones. For each language the best comes first. Fails with
  /// `unsupported` where the phone has none.
  @async
  List<NativeVoice> voices();

  /// Reads it after everything given before. Completes when the system has it, long
  /// before it is said. Fails with `unsupported` where there is no voice for the
  /// language, and with `failed` where the voice does not take it.
  @async
  void speak(NativeSentence sentence);

  /// Silence at once. No event follows about what was given before, not even
  /// about what [speak] is still working on.
  void stop();
}

enum VoiceFault {
  /// The voice comes from the network, and there is none.
  offline,
  failed,
}

/// Those of one sentence come in this order, but one that failed may be told while
/// the one before is still read.
sealed class VoiceEvent {}

class VoiceStarted extends VoiceEvent {
  VoiceStarted(this.id);

  String id;
}

/// Reads the letters from [from] to [to] now, as Dart counts them. Not every voice
/// tells.
class VoiceReached extends VoiceEvent {
  VoiceReached(this.id, this.from, this.to);

  String id;
  int from;
  int to;
}

/// May come without a [VoiceStarted], when there was nothing to say.
class VoiceEnded extends VoiceEvent {
  VoiceEnded(this.id);

  String id;
}

/// What was given after it is still read.
class VoiceFailed extends VoiceEvent {
  VoiceFailed(this.id, this.fault);

  String id;
  VoiceFault fault;
}
