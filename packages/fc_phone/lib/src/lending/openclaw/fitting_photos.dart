import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart'
    show LibraryPhoto, LibraryPhotos, PhotosQuery;

import '../../phone/phone_error.dart';
import '../../phone/pictures.dart';

/// The latest photos, as large as one answer to an agent can carry.
///
/// Asks for smaller pictures until they fit, first with less quality and then
/// with less size. What does not fit in the end is left out.
Future<LibraryPhotos> fittingPhotos(
  PhotoLibrary library,
  PhotosQuery query,
  CancelToken cancel,
) async {
  var size = query.maxWidth;
  var quality = query.quality;
  while (true) {
    cancel.throwIfCancelled();
    final files = await library.latest(
      limit: query.limit,
      maxSize: size,
      quality: quality,
    );
    try {
      final sizes = [
        for (final file in files) _encoded(await File(file.path).length()),
      ];
      final excess = max(
        sizes.fold(0, max) / LibraryPhotos.maxPhotoChars,
        sizes.fold(0, (a, b) => a + b) / LibraryPhotos.maxTotalChars,
      );
      // Below this nothing can be recognized any more.
      final isLast = size <= 160;
      if (excess <= 1 || isLast) {
        return LibraryPhotos(await _read(files, sizes));
      }
      if (quality > 0.25 && excess < 3) {
        quality = max(0.25, quality - 0.15);
      } else {
        quality = min(quality, 0.6);
        // The bytes grow with the area.
        final factor = min(0.75, 0.9 / sqrt(excess));
        size = max(160, (size * factor).floor());
      }
    } on FileSystemException {
      throw const PhoneFailed('The photos could not be read.');
    } finally {
      for (final file in files) {
        await discard(file);
      }
    }
  }
}

Future<List<LibraryPhoto>> _read(List<PhoneFile> files, List<int> sizes) async {
  final photos = <LibraryPhoto>[];
  var total = 0;
  for (final (index, file) in files.indexed) {
    if (sizes[index] > LibraryPhotos.maxPhotoChars) continue;
    total += sizes[index];
    if (total > LibraryPhotos.maxTotalChars) break;
    photos.add((
      base64: base64Encode(await File(file.path).readAsBytes()),
      width: file.width ?? 0,
      height: file.height ?? 0,
      createdAt: file.takenAt,
    ));
  }
  return photos;
}

int _encoded(int bytes) => (bytes + 2) ~/ 3 * 4;

/// Deletes a temporary file of the phone.
Future<void> discard(PhoneFile file) async {
  try {
    await File(file.path).delete();
  } on FileSystemException {
    // It is in the directory for temporary files, which the system empties.
  }
}
