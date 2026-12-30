import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../services/agents/agent_origins.dart';

/// A path that must not be used, with a sentence the model can act on.
final class WorkspacePathException implements Exception {
  const WorkspacePathException(this.message);

  final String message;

  @override
  String toString() => 'WorkspacePathException: $message';
}

/// Confines paths written by a model, a client or a stranger to one directory.
///
/// Every symbolic link is resolved before the check, also when the target does
/// not exist yet: then its nearest existing ancestor is resolved. The result
/// contains no links, so using it later cannot lead elsewhere unless somebody
/// replaces a directory in between. Dart cannot open a file relative to a
/// directory handle, which would close that gap for good; [readRegularFile] and
/// [replaceFile] therefore check again right around the access, without
/// yielding to other code of this isolate.
///
/// Names are compared as the file system stores them. A path with other
/// capitals or in another Unicode form either resolves to the real entry or
/// does not exist, so it never widens the check.
final class WorkspacePaths {
  WorkspacePaths(this.root);

  /// Absolute path of the directory. It is created on first use.
  final String root;

  static final Random _random = Random.secure();

  /// The root without symbolic links.
  String get realRoot {
    final directory = Directory(root);
    try {
      if (!directory.existsSync()) directory.createSync(recursive: true);
      return directory.resolveSymbolicLinksSync();
    } on FileSystemException {
      throw const WorkspacePathException('The workspace is not available.');
    }
  }

  /// The absolute path, free of links, that [path] stands for. It need not
  /// exist. Throws a [WorkspacePathException] when it is outside the root.
  ///
  /// [path] is relative to the root, or absolute and below it. One that names the
  /// workspace this agent had in version 1 stands for the same file in this one.
  String resolve(String path) {
    _checkSpelling(path);
    final real = realRoot;
    final logical = p.posix.normalize(
      p.posix.isAbsolute(path) ? path : p.posix.join(real, path),
    );
    // Lexical check first, so that nothing outside is even looked at. The root
    // may be reached through a link itself, as /var is on Apple systems.
    final logicalRoot = p.posix.normalize(p.posix.absolute(root));
    final String inside;
    if (_isInside(real, logical)) {
      inside = logical;
    } else if (_isInside(logicalRoot, logical)) {
      inside = p.posix.join(real, p.posix.relative(logical, from: logicalRoot));
    } else if (_inVersion1.firstMatch(path) case final match?
        when AgentOrigins(p.dirname(root)).wasIn(match[1]!)) {
      // What follows is judged like any other path.
      return resolve(p.posix.join('.', match[2]));
    } else {
      throw _outside(path);
    }

    var current = p.posix.normalize(inside);
    final missing = <String>[];
    while (FileSystemEntity.typeSync(current, followLinks: false) ==
        FileSystemEntityType.notFound) {
      if (current == real) break;
      missing.insert(0, p.posix.basename(current));
      current = p.posix.dirname(current);
    }
    final String resolved;
    try {
      resolved = File(current).resolveSymbolicLinksSync();
    } on FileSystemException {
      // A dangling link would be created at its target by a write.
      throw WorkspacePathException(
        '"${_shown(path)}" is a broken link and cannot be used.',
      );
    }
    final full = p.posix.joinAll([resolved, ...missing]);
    if (!_isInside(real, full)) throw _outside(path);
    return full;
  }

  /// [absolute] relative to the root, with forward slashes; `.` for the root.
  String relative(String absolute) =>
      p.posix.relative(absolute, from: realRoot);

  /// Reads a file that [resolve] returned. Refuses anything that is not a
  /// regular file: reading a named pipe would block for ever.
  Uint8List readRegularFile(String resolved, {int? maxBytes, int start = 0}) {
    _requireRegular(resolved);
    final file = File(resolved).openSync();
    try {
      if (resolve(resolved) != resolved) throw _outside(resolved);
      final length = file.lengthSync();
      final from = min(start, length);
      file.setPositionSync(from);
      return file.readSync(min(maxBytes ?? length, length - from));
    } finally {
      file.closeSync();
    }
  }

  /// Writes a file that [resolve] returned, all of it or not at all, creating
  /// missing directories.
  ///
  /// The content goes to a temporary file that is then renamed, which replaces
  /// a link at the destination instead of following it.
  void replaceFile(String resolved, List<int> bytes) {
    if (resolved == realRoot) {
      throw const WorkspacePathException('The path is a directory.');
    }
    final parent = p.posix.dirname(resolved);
    Directory(parent).createSync(recursive: true);
    if (resolve(parent) != parent) throw _outside(resolved);
    if (FileSystemEntity.isDirectorySync(resolved)) {
      throw const WorkspacePathException('The path is a directory.');
    }
    final mode = File(resolved).existsSync()
        ? FileStat.statSync(resolved).mode & 0x1ff
        : null;
    final suffix = _random.nextInt(1 << 32).toRadixString(16);
    final temporary = File(p.posix.join(parent, '.fc-write-$suffix.tmp'))
      ..createSync(exclusive: true);
    try {
      temporary.writeAsBytesSync(bytes, flush: true);
      if (mode != null && mode & 0x49 != 0 && !Platform.isIOS) {
        // Keep a script executable. iOS cannot start processes and has none.
        Process.runSync('chmod', [mode.toRadixString(8), temporary.path]);
      }
      if (resolve(parent) != parent) throw _outside(resolved);
      temporary.renameSync(resolved);
    } finally {
      if (temporary.existsSync()) temporary.deleteSync();
    }
  }

  static bool _isInside(String root, String path) =>
      path == root || p.posix.isWithin(root, path);

  static void _requireRegular(String path) {
    final type = FileSystemEntity.typeSync(path);
    if (type == FileSystemEntityType.file) return;
    throw WorkspacePathException(switch (type) {
      FileSystemEntityType.notFound => 'The file does not exist.',
      FileSystemEntityType.directory => 'The path is a directory.',
      _ => 'Only regular files can be read.',
    });
  }

  static void _checkSpelling(String path) {
    if (path.trim().isEmpty) {
      throw const WorkspacePathException('The path is empty.');
    }
    if (path.length > 4096) {
      throw const WorkspacePathException('The path is too long.');
    }
    if (_unprintable.hasMatch(path)) {
      throw const WorkspacePathException(
        'The path contains control or invisible characters.',
      );
    }
    if (path == '~' || path.startsWith('~/')) {
      throw const WorkspacePathException(
        'There is no home directory. Use a path relative to the workspace.',
      );
    }
    if (path.contains('://')) {
      throw const WorkspacePathException(
        'This is a URL, not a file. Use a path relative to the workspace.',
      );
    }
  }

  /// Where version 1 had the files of an agent. It named this directory in every
  /// prompt, so agents wrote it into their skills, notes and tasks.
  static final RegExp _inVersion1 = RegExp(
    r'^/(?:.*?/)?flutterclaw/(workspace|agents/[0-9a-f-]{36})(?:/+(.*))?$',
  );

  /// Control characters, and those that make a name look like another one.
  static final RegExp _unprintable = RegExp(
    '[\u0000-\u001f\u007f\u200b\u200e\u200f\u202a-\u202e\u2060-\u2069\ufeff]',
  );

  static WorkspacePathException _outside(String path) => WorkspacePathException(
    '"${_shown(path)}" is outside the workspace. Only files in the workspace '
    'can be used.',
  );

  static String _shown(String path) =>
      path.length <= 120 ? path : '${path.substring(0, 120)}…';
}
