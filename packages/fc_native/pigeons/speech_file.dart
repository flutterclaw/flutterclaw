// The voice of the phone writing into a file. Generate with tool/gen_pigeon.sh.
import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'fc_native',
    dartOut: 'lib/src/speech_file.g.dart',
    kotlinOut:
        'android/src/main/kotlin/ai/flutterclaw/fc_native/SpeechFile.g.kt',
    kotlinOptions: KotlinOptions(
      package: 'ai.flutterclaw.fc_native',
      errorClassName: 'NativeError',
      includeErrorClass: false,
    ),
    swiftOut: 'ios/fc_native/Sources/fc_native/SpeechFile.g.swift',
    swiftOptions: SwiftOptions(
      errorClassName: 'NativeError',
      includeErrorClass: false,
    ),
  ),
)
@HostApi()
abstract class SpeechFileHostApi {
  /// Writes [text], spoken, into a new file at [path] as AAC in an MPEG-4 file,
  /// or with [opus] as Opus in an Ogg file, without playing anything. A voice and
  /// a speed as for reading aloud. Fails with `unsupported` where there is no
  /// voice for the language or the system writes no Opus, and with `failed` where
  /// the voice does not write the file.
  @async
  void write(
    String text,
    String path,
    String? voiceId,
    String language,
    double speed,
    bool opus,
  );
}
