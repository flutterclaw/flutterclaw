import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../api/agent.dart';
import '../../api/catalog.dart';
import '../../api/runtime.dart';
import '../../kernel/kernel.dart';
import '../../kernel/refuse.dart';
import '../../tools/files/workspace_path.dart';
import '../agents/agent_origins.dart';
import '../shared/trash.dart';

/// The workspace of an agent for clients that show and edit files.
///
/// Paths are relative to the workspace and cannot leave it, also not through
/// links. Hidden entries, which include the trash, are not listed.
final class LocalFiles implements FileService {
  const LocalFiles(this._kernel);

  static const int _maxRead = 50 * 1024 * 1024;
  static const int _maxEntries = 5000;
  static const String trashName = '.trash';

  final Kernel _kernel;

  WorkspacePaths _paths(String agentId) =>
      WorkspacePaths(requireAgent(_kernel, agentId).workspace);

  @override
  Future<List<FileEntry>> list(String agentId, String path) => _guard(() {
    final paths = _paths(agentId);
    final directory = Directory(_resolve(paths, path));
    if (!directory.existsSync()) {
      throw notFound('path', 'There is no folder "$path".');
    }
    final entries = [
      for (final entry in directory.listSync(followLinks: false))
        if (!p.basename(entry.path).startsWith('.') &&
            (entry is File || entry is Directory))
          _entry(paths, entry),
    ];
    if (entries.length > _maxEntries) entries.length = _maxEntries;
    return entries..sort(
      (a, b) => a.isDirectory == b.isDirectory
          ? a.name.toLowerCase().compareTo(b.name.toLowerCase())
          : a.isDirectory
          ? -1
          : 1,
    );
  });

  static FileEntry _entry(WorkspacePaths paths, FileSystemEntity entry) {
    final stat = entry.statSync();
    final isDirectory = entry is Directory;
    return FileEntry(
      name: p.basename(entry.path),
      path: paths.relative(entry.path),
      isDirectory: isDirectory,
      bytes: isDirectory ? 0 : stat.size,
      modifiedAt: stat.modified.toUtc(),
    );
  }

  @override
  Future<List<int>> read(String agentId, String path, {int? maxBytes}) =>
      _guard(() {
        final paths = _paths(agentId);
        final file = _resolve(paths, path);
        if (maxBytes == null &&
            File(file).existsSync() &&
            File(file).lengthSync() > _maxRead) {
          throw invalid('path', 'The file is too large to be read at once.');
        }
        return paths.readRegularFile(file, maxBytes: maxBytes);
      });

  @override
  Future<void> write(
    String agentId,
    String path,
    List<int> bytes, {
    List<int>? base,
  }) => _guard(() {
    final agent = requireAgent(_kernel, agentId);
    final paths = WorkspacePaths(agent.workspace);
    final file = _resolve(paths, path);
    // Nothing waits between this and the writing.
    if (base != null && !_says(paths, file, base)) {
      throw changedMeanwhile(p.basename(file));
    }
    // Whoever knows what was there has the text before them. A file that is only
    // put there can be from anywhere.
    if (base != null &&
        paths.relative(file) == AgentDocument.instructions.fileName) {
      AgentOrigins(agent.home).addOfUser(
        utf8.decode(bytes, allowMalformed: true),
        before: utf8.decode(base, allowMalformed: true),
      );
    }
    paths.replaceFile(file, bytes);
  });

  static bool _says(WorkspacePaths paths, String file, List<int> bytes) {
    final type = FileSystemEntity.typeSync(file, followLinks: false);
    if (type == FileSystemEntityType.notFound) return bytes.isEmpty;
    // One byte more than expected already tells that it is another text.
    final now = paths.readRegularFile(file, maxBytes: bytes.length + 1);
    if (now.length != bytes.length) return false;
    for (var at = 0; at < bytes.length; at++) {
      if (now[at] != bytes[at]) return false;
    }
    return true;
  }

  @override
  Future<void> createDirectory(String agentId, String path) => _guard(() {
    final directory = _resolve(_paths(agentId), path);
    if (FileSystemEntity.typeSync(directory, followLinks: false) ==
        FileSystemEntityType.file) {
      throw invalid('path', 'There is already a file "$path".');
    }
    Directory(directory).createSync(recursive: true);
  });

  @override
  Future<void> move(
    String agentId,
    String from,
    String to, {
    bool replace = false,
  }) => _guard(() {
    final paths = _paths(agentId);
    final source = _existing(paths, from);
    final target = _resolve(paths, to);
    if (source == target) return;
    if (p.isWithin(source, target)) {
      throw invalid('to', 'A folder cannot be moved into itself.');
    }
    // A file system that ignores capitals finds the same entry when only they
    // change; that is a rename and not a conflict.
    final isTaken =
        FileSystemEntity.typeSync(target, followLinks: false) !=
            FileSystemEntityType.notFound &&
        !FileSystemEntity.identicalSync(source, target);
    if (!isTaken) {
      Directory(p.dirname(target)).createSync(recursive: true);
      _entity(source).renameSync(target);
      return;
    }
    if (!replace || !_isFile(source) || !_isFile(target)) {
      throw invalid('to', 'There is already an entry "$to".');
    }
    // Renamed and not copied, which works also when the phone is full.
    final replaced = _trash(paths).add(
      File(target),
      now: _kernel.now,
      from: paths.relative(target),
      isVersion: true,
    );
    try {
      File(source).renameSync(target);
    } on FileSystemException {
      File(replaced).renameSync(target);
      rethrow;
    }
  });

  @override
  Future<void> delete(String agentId, String path) => _guard(() {
    final paths = _paths(agentId);
    final source = _existing(paths, path);
    final trash = _trash(paths);
    if (source == trash.path || p.isWithin(trash.path, source)) {
      _entity(source).deleteSync(recursive: true);
    } else {
      trash.add(
        _entity(source),
        now: _kernel.now,
        from: paths.relative(source),
      );
    }
  });

  /// Empties the workspace trash of what is older than 30 days. Called by the
  /// housekeeping.
  void purgeTrash() {
    for (final agent in _kernel.agents.all) {
      Trash(p.join(agent.workspace, trashName)).purge(now: _kernel.now);
    }
  }

  static Trash _trash(WorkspacePaths paths) =>
      Trash(p.join(paths.realRoot, trashName));

  static bool _isFile(String path) =>
      FileSystemEntity.typeSync(path, followLinks: false) ==
      FileSystemEntityType.file;

  static FileSystemEntity _entity(String path) =>
      switch (FileSystemEntity.typeSync(path, followLinks: false)) {
        FileSystemEntityType.directory => Directory(path),
        FileSystemEntityType.link => Link(path),
        _ => File(path),
      };

  /// `''`, `.` and `/` are the workspace itself for clients.
  static String _resolve(WorkspacePaths paths, String path) =>
      paths.resolve(path.isEmpty || path == '/' ? '.' : path);

  /// The entry itself, not what it leads to when it is a link: deleting a link
  /// must not delete the folder behind it.
  static String _existing(WorkspacePaths paths, String path) {
    final normal = p.normalize(path);
    final name = p.basename(normal);
    if (path.isEmpty || name == '.' || name == '..' || name == p.separator) {
      throw invalid('path', 'The workspace itself cannot be moved or deleted.');
    }
    final entry = p.join(paths.resolve(p.dirname(normal)), name);
    if (entry == paths.realRoot || !p.isWithin(paths.realRoot, entry)) {
      throw invalid('path', 'The workspace itself cannot be moved or deleted.');
    }
    if (FileSystemEntity.typeSync(entry, followLinks: false) ==
        FileSystemEntityType.notFound) {
      throw notFound('path', 'There is no "$path".');
    }
    return entry;
  }

  static Future<T> _guard<T>(T Function() body) async {
    try {
      return body();
    } on WorkspacePathException catch (error) {
      throw invalid('path', error.message);
    } on FileSystemException catch (error) {
      throw storageRefusal(
        error,
        'The phone could not read or write the file.',
      );
    }
  }
}
