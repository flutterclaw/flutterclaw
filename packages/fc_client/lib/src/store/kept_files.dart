import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:path/path.dart' as p;

import '../api/files.dart';

/// Reads the bytes of the file at [path].
typedef FileReader = Stream<List<int>> Function(String path);

/// Writes down files of the user as JSON, and the directory where the outbox
/// keeps its copies.
///
/// The system moves the directories of an app when it updates it, so a file in
/// [directory] is remembered by its name only.
final class KeptFiles {
  KeptFiles(this.directory, {this._read = _readFile});

  /// Absolute.
  final String directory;
  final FileReader _read;

  static Stream<List<int>> _readFile(String path) => File(path).openRead();

  String pathOf(String copy) => p.join(directory, copy);

  /// The name of the copy at [path], or null if the file is somewhere else.
  String? copyAt(String path) =>
      p.equals(p.dirname(path), directory) ? p.basename(path) : null;

  /// Null in the place of the path stands for a file whose bytes are not on
  /// this phone.
  JsonMap encode(ChatFile file) {
    final path = file is LocalFile ? file.path : null;
    final copy = path == null ? null : copyAt(path);
    return withoutNulls({
      'id': file.id,
      'name': file.name,
      'type': file.mimeType,
      'size': file.size,
      'width': file.width,
      'height': file.height,
      'duration_ms': file.duration?.inMilliseconds,
      'path': copy == null ? path : null,
      'copy': copy,
    });
  }

  /// [copy] replaces the place that was written down, [size] the size. A file
  /// without a place gets an empty path, at which nothing can be read.
  LocalFile decode(JsonMap json, {String? copy, int? size}) {
    final kept = copy ?? json.text('copy');
    final milliseconds = json.integer('duration_ms');
    return LocalFile(
      id: json.str('id') ?? '',
      name: json.str('name') ?? '',
      mimeType: json.str('type') ?? 'application/octet-stream',
      path: kept == null ? json.str('path') ?? '' : pathOf(kept),
      size: size ?? json.integer('size') ?? 0,
      width: json.integer('width'),
      height: json.integer('height'),
      duration: milliseconds == null
          ? null
          : Duration(milliseconds: milliseconds),
      read: _read,
    );
  }
}
