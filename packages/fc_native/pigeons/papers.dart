// Reads PDF files. Generate with tool/gen_pigeon.sh.
import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'fc_native',
    dartOut: 'lib/src/papers.g.dart',
    kotlinOut: 'android/src/main/kotlin/ai/flutterclaw/fc_native/Papers.g.kt',
    kotlinOptions: KotlinOptions(
      package: 'ai.flutterclaw.fc_native',
      errorClassName: 'NativeError',
      includeErrorClass: false,
    ),
    swiftOut: 'ios/fc_native/Sources/fc_native/Papers.g.swift',
    swiftOptions: SwiftOptions(
      errorClassName: 'NativeError',
      includeErrorClass: false,
    ),
  ),
)
class NativePaper {
  NativePaper({required this.id, required this.pages});

  String id;
  int pages;
}

/// Pages are counted from 1. Everything fails with `notFound` for a file, a page or
/// an [NativePaper.id] that is not there. What is open is closed when Dart ends.
@HostApi()
abstract class PapersHostApi {
  /// Fails with `protected` when the password is missing or wrong, and with
  /// `failed` when the file is no PDF. Android before version 15 cannot use a
  /// password unless Google Play brought it a newer reader: then `unsupported`.
  @async
  NativePaper open(String path, String? password);

  /// Empty for a page that is a picture, such as a scan. Android fails with
  /// `unsupported` where it cannot use a password.
  @async
  String text(String id, int page);

  /// A JPEG on white, with its longer side [maxSize] pixels long, 4096 at most.
  @async
  Uint8List picture(String id, int page, int maxSize);

  @async
  void close(String id);
}
