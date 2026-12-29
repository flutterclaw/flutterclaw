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

  /// Moves the picture at [path], as it is, whatever its format.
  Future<PhoneFile> original(String path, {String? name}) async {
    final bytes = await _beginningOf(path);
    final (type, ending) = switch (pictureFormat(bytes)) {
      final known? => known,
      null => throw const PhoneFailed(
        'That picture is in a format that is not known.',
      ),
    };
    final target = await _files.reserve('photo.$ending');
    await _move(path, target);
    return PhoneFile(path: target, mimeType: type, name: name);
  }

  static Future<Uint8List> _beginningOf(String path) async {
    final file = await File(path).open();
    try {
      return await file.read(16);
    } finally {
      await file.close();
    }
  }

  static Future<void> _move(String path, String target) async {
    final source = File(path);
    try {
      await source.rename(target);
    } on FileSystemException {
      // Another file system.
      await source.copy(target);
      await discard(path);
    }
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
    await _move(path, target);
    return PhoneFile(
      path: target,
      mimeType: isQuickTime ? 'video/quicktime' : 'video/mp4',
      duration: duration,
      takenAt: takenAt,
    );
  }
}
