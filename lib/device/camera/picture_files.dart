import 'dart:io';
import 'dart:typed_data';

import 'package:fc_phone/fc_phone.dart';

import 'image_bytes.dart';
import 'temp_files.dart';

/// Turns what the camera and the pickers wrote into the files callers get.
final class PictureFiles {
  const PictureFiles(this._files);

  final TemporaryFiles _files;

  /// A copy of the picture at [path] without metadata. [path] is deleted.
  Future<PhoneFile> picture(
    String path, {
    String? name,
    DateTime? takenAt,
  }) async {
    try {
      return await bytes(
        await File(path).readAsBytes(),
        name: name,
        takenAt: takenAt,
      );
    } finally {
      await discard(path);
    }
  }

  Future<PhoneFile> bytes(
    Uint8List source, {
    String? name,
    DateTime? takenAt,
  }) async {
    final clean = cleanPicture(source);
    if (clean == null) {
      throw const PhoneFailed(
        'That picture is in a format that cannot be read.',
      );
    }
    final file = File(await _files.reserve('photo.${clean.extension}'));
    await file.writeAsBytes(clean.bytes, flush: true);
    return PhoneFile(
      path: file.path,
      mimeType: clean.mimeType,
      name: name,
      width: clean.width,
      height: clean.height,
      takenAt: takenAt ?? clean.takenAt,
    );
  }

  /// Moves the video at [path], as it is.
  Future<PhoneFile> video(
    String path, {
    Duration? duration,
    DateTime? takenAt,
  }) async {
    final isQuickTime = path.toLowerCase().endsWith('.mov');
    final target = await _files.reserve(
      isQuickTime ? 'video.mov' : 'video.mp4',
    );
    final source = File(path);
    try {
      await source.rename(target);
    } on FileSystemException {
      // Another file system.
      await source.copy(target);
      await discard(path);
    }
    return PhoneFile(
      path: target,
      mimeType: isQuickTime ? 'video/quicktime' : 'video/mp4',
      duration: duration,
      takenAt: takenAt,
    );
  }
}
