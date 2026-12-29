import 'dart:io';

import 'package:fc_llm/fc_llm.dart' show MediaPart;

import '../../phone/pictures.dart';
import '../phone_tool.dart';

/// What a model may be given at once.
const int _maxLookedAt = 8 * 1024 * 1024;

/// Files that are bigger than this are not taken into the workspace.
const int maxIncomingBytes = 100 * 1024 * 1024;

/// Moves what the phone made into [folder] of the workspace and returns what
/// the model reads about each file, with the pictures to look at.
///
/// Nothing stays in the temporary directory, also when something fails.
Future<({List<Map<String, Object?>> files, List<MediaPart> media})> takeIn(
  ToolRequest request,
  List<PhoneFile> incoming, {
  required String folder,
  required String stem,
  bool isLookedAt = true,
  int maxBytes = maxIncomingBytes,
}) async {
  final workspace = request.workspace;
  final files = <Map<String, Object?>>[];
  final media = <MediaPart>[];
  try {
    for (final file in incoming) {
      request.cancel.throwIfCancelled();
      final source = File(file.path);
      final length = source.existsSync() ? source.lengthSync() : 0;
      final name =
          file.name ??
          '$stem-${_stamp(request, file)}'
              '${_endingOf(file)}';
      if (length > maxBytes) {
        files.add({
          'name': name,
          'skipped': 'larger than ${maxBytes >> 20} MB',
        });
        continue;
      }
      final kept = workspace.keep(file, folder: folder, name: name);
      final shown = workspace.relative(kept);
      files.add({
        'path': shown,
        'type': file.mimeType,
        'bytes': length,
        if (file.width != null && file.height != null)
          'size': '${file.width}x${file.height}',
        if (file.duration case final duration?) 'seconds': duration.inSeconds,
        if (file.takenAt case final taken?)
          'taken_at': request.zone.text(taken),
      });
      if (isLookedAt &&
          file.mimeType.startsWith('image/') &&
          length <= _maxLookedAt) {
        media.add(
          await request.media.attach(
            kept,
            mimeType: file.mimeType,
            name: shown.split('/').last,
          ),
        );
      }
    }
  } finally {
    // What was moved is gone already.
    incoming.forEach(WorkspaceFolder.discard);
  }
  return (files: files, media: media);
}

String _stamp(ToolRequest request, PhoneFile file) => request.zone
    .text(file.takenAt ?? request.clock.now())
    .substring(0, 19)
    .replaceAll(RegExp('[-:]'), '')
    .replaceAll('T', '-');

String _endingOf(PhoneFile file) => switch (file.mimeType) {
  'image/jpeg' => '.jpg',
  'image/png' => '.png',
  'image/heic' => '.heic',
  'video/mp4' => '.mp4',
  'video/quicktime' => '.mov',
  _ => '',
};
