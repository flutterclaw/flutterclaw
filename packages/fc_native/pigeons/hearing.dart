// Writes down recordings with the recognition of the phone.
// Generate with tool/gen_pigeon.sh.
import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'fc_native',
    dartOut: 'lib/src/hearing.g.dart',
    kotlinOut: 'android/src/main/kotlin/ai/flutterclaw/fc_native/Hearing.g.kt',
    kotlinOptions: KotlinOptions(
      package: 'ai.flutterclaw.fc_native',
      errorClassName: 'NativeError',
      includeErrorClass: false,
    ),
    swiftOut: 'ios/fc_native/Sources/fc_native/Hearing.g.swift',
    swiftOptions: SwiftOptions(
      errorClassName: 'NativeError',
      includeErrorClass: false,
    ),
  ),
)
@HostApi()
abstract class HearingHostApi {
  /// What is said in the sound file at [path], empty when nobody speaks. The
  /// sound stays on the phone. [language] is a BCP 47 tag; null takes that of the
  /// phone.
  ///
  /// Null when this phone cannot do it: before Android 13, without a recognition
  /// that works offline in this language, without the permission for the
  /// microphone, on iOS for speech recognition, or for a kind of file it does
  /// not know. It never asks for a permission.
  @async
  String? transcribe(String path, String? language);
}
