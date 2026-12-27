import 'dart:typed_data';

import 'package:fc_runtime/fc_runtime.dart';

import '../../encode/media_paths.dart';
import '../rest_error.dart';
import 'workspace_paths.dart';

/// The largest file that is read or written in one request.
const int maxFileBytes = 16 * 1024 * 1024;

/// A file a client named: one of the workspace of an agent, or one of a
/// message.
final class SharedFile {
  const SharedFile({
    required this.path,
    required this.name,
    required this.size,
    required this.modifiedAt,
    required this._open,
  });

  /// The path the client sees.
  final String path;
  final String name;
  final int size;

  /// Null when the phone does not know, as for files of messages.
  final DateTime? modifiedAt;
  final Future<Uint8List> Function(int maxBytes) _open;

  /// The first [maxBytes] bytes, or all of the file.
  Future<Uint8List> read([int maxBytes = maxFileBytes]) => _open(maxBytes);
}

/// The relative path inside a workspace that [path] means. Refuses with 403
/// what points anywhere else.
String workspacePath(String path) =>
    VirtualWorkspace.relative(path) ??
    (throw const RestError(403, 'Path is outside the workspace.'));

/// The entry at [relative], or null when there is none. The workspace itself
/// is a directory with an empty path.
Future<FileEntry?> entryAt(
  FileService files,
  String agentId,
  String relative,
) async {
  if (relative.isEmpty) {
    return FileEntry(
      name: 'workspace',
      path: '',
      isDirectory: true,
      bytes: 0,
      modifiedAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
  }
  final slash = relative.lastIndexOf('/');
  final parent = slash < 0 ? '' : relative.substring(0, slash);
  final name = relative.substring(slash + 1);
  try {
    final entries = await files.list(agentId, parent);
    return entries.where((entry) => entry.name == name).firstOrNull;
  } on RuntimeRefusal catch (refused) {
    if (refused.reason == RefusalReason.notFound) return null;
    rethrow;
  }
}

/// The file at [path]. Answers 404 when there is none and 400 for a folder.
Future<SharedFile> sharedFile(
  ClawRuntime runtime,
  String agentId,
  String path,
) async {
  if (MediaPaths.find(runtime.media, path) case final stored?) {
    return SharedFile(
      path: path,
      name: stored.name,
      size: stored.blob.bytes,
      modifiedAt: null,
      open: (max) => _collect(runtime.media.open(stored.blob), max),
    );
  }
  final relative = workspacePath(path);
  final entry = await entryAt(runtime.files, agentId, relative);
  if (entry != null && entry.isDirectory) {
    throw const RestError.badRequest('Path is not a file');
  }
  if (entry == null) {
    // Hidden files are not listed, and can be read all the same.
    final bytes = await _readHidden(runtime.files, agentId, relative);
    return SharedFile(
      path: VirtualWorkspace.of(relative),
      name: relative.split('/').last,
      size: bytes.length,
      modifiedAt: null,
      open: (max) async =>
          bytes.length <= max ? bytes : Uint8List.sublistView(bytes, 0, max),
    );
  }
  return SharedFile(
    path: VirtualWorkspace.of(relative),
    name: entry.name,
    size: entry.bytes,
    modifiedAt: entry.modifiedAt,
    open: (max) async => Uint8List.fromList(
      await runtime.files.read(agentId, relative, maxBytes: max),
    ),
  );
}

Future<Uint8List> _readHidden(
  FileService files,
  String agentId,
  String relative,
) async {
  if (!relative.split('/').last.startsWith('.')) {
    throw const RestError.notFound('File not found');
  }
  try {
    return Uint8List.fromList(
      await files.read(agentId, relative, maxBytes: maxFileBytes + 1),
    );
  } on RuntimeRefusal {
    throw const RestError.notFound('File not found');
  }
}

Future<Uint8List> _collect(Stream<List<int>> chunks, int maxBytes) async {
  final bytes = BytesBuilder(copy: false);
  try {
    await for (final chunk in chunks) {
      bytes.add(chunk);
      if (bytes.length >= maxBytes) break;
    }
  } on Exception {
    throw const RestError.notFound('File not found');
  }
  final all = bytes.takeBytes();
  return all.length <= maxBytes ? all : Uint8List.sublistView(all, 0, maxBytes);
}
