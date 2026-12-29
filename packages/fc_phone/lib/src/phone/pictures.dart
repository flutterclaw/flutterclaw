import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

/// A file the phone made for whoever asked. It lies in a directory for temporary
/// files and belongs to the caller, who moves or deletes it.
@immutable
final class PhoneFile {
  const PhoneFile({
    required this.path,
    required this.mimeType,
    this.name,
    this.width,
    this.height,
    this.duration,
    this.takenAt,
  });

  final String path;
  final String mimeType;

  /// The name it had where it came from.
  final String? name;
  final int? width;
  final int? height;
  final Duration? duration;
  final DateTime? takenAt;
}

enum CameraSide { front, back }

abstract interface class Camera {
  Future<Set<CameraSide>> sides();

  /// Takes a picture without the user doing anything. The app shows that it
  /// does, for [askedBy] and with a way to stop it, for [delay] before.
  Future<PhoneFile> snap({
    required String askedBy,
    CameraSide side = CameraSide.back,
    int maxSize = 1600,
    double quality = 0.85,
    Duration delay = const Duration(seconds: 3),
    CancelToken? cancel,
  });

  /// Films without the user doing anything, and shows it as [snap] does.
  Future<PhoneFile> film({
    required String askedBy,
    required Duration duration,
    CameraSide side = CameraSide.back,
    bool withSound = true,
    CancelToken? cancel,
  });

  /// Opens the camera for the user. Null when they did not take a picture.
  /// [maxSize] and [quality] are for a picture: its longer side in pixels and
  /// its JPEG quality, [maxLength] for a video. Not every camera app of Android
  /// keeps to it.
  Future<PhoneFile?> letUserTake({
    bool isVideo = false,
    Duration? maxLength,
    int maxSize = 1600,
    double quality = 0.85,
  });

  /// Lets the user point the camera at a QR code or a barcode. Null when they
  /// closed it.
  Future<ScannedCode?> scan({CancelToken? cancel});

  /// Reads all codes in a picture that is a file already. Uses no camera and asks
  /// for nothing.
  Future<List<ScannedCode>> readCodes(String path);
}

@immutable
final class ScannedCode {
  const ScannedCode(this.text, {this.format});

  final String text;

  /// Such as `qr` or `ean13`.
  final String? format;
}

abstract interface class PhotoLibrary {
  /// The newest first.
  Future<List<PhoneFile>> latest({
    int limit = 1,
    int maxSize = 1600,
    double quality = 0.85,
  });

  /// Lets the user choose. Empty when they closed it. Needs no permission.
  ///
  /// An [original] is the file as it is, whatever its size and format, with all
  /// it says about itself, such as where it was taken.
  Future<List<PhoneFile>> pick({
    int limit = 10,
    int maxSize = 1600,
    double quality = 0.85,
    bool original = false,
  });
}
