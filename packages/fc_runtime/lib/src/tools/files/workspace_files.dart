import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../api/tool.dart';
import '../../services/cron/heartbeat_routine.dart';
import '../../services/shared/trash.dart';
import '../../services/skills/skill_copies.dart';
import '../pipeline/spill_store.dart';
import '../tool_failure.dart';
import 'edit/text_file.dart';
import 'workspace_path.dart';

/// The files of one call: paths written by the model, checked and explained in
/// words it can act on.
final class WorkspaceFiles {
  WorkspaceFiles(ToolContext context)
    : _paths = WorkspacePaths(context.workspace);

  static const int maxTextBytes = 20 * 1024 * 1024;

  /// Where deleted files and earlier versions wait, inside the workspace.
  static const String trashName = '.trash';

  final WorkspacePaths _paths;

  /// Absolute path without links. Throws a [ToolFailure] when it is not
  /// allowed.
  String resolve(String path) => _explained(() => _paths.resolve(path.trim()));

  /// Like [resolve], for a path that is going to be changed.
  String resolveForWriting(String path) {
    if (SpillStore.isSpillPath(path.trim())) {
      throw const ToolFailure(
        'Saved tool results can only be read. Choose another path.',
      );
    }
    final resolved = resolve(path);
    if (resolved == _paths.realRoot) {
      throw const ToolFailure('The path is the workspace itself, not a file.');
    }
    if (p.posix.split(relative(resolved)).first == SkillCopies.folderName) {
      throw const ToolFailure(
        'These are copies of skills, which are made new when the skill is '
        'loaded. Change a skill with skill_manage, or choose another path.',
      );
    }
    return resolved;
  }

  /// Whether one of [paths] is a file whose text the agent follows later: the
  /// instructions it reads in every conversation, or the tasks of the heartbeat.
  /// Null, for paths nobody knows, counts as one.
  bool areInstructions(List<String>? paths) =>
      paths?.any((path) {
        try {
          return const {
            'agents.md',
            'heartbeat.md',
          }.contains(relative(resolve(path)).toLowerCase());
        } on ToolFailure {
          return false;
        }
      }) ??
      true;

  /// Whether [path] is the list of tasks of the heartbeat.
  bool isTaskList(String path) =>
      relative(resolve(path)).toLowerCase() ==
      HeartbeatRoutine.document.toLowerCase();

  /// The path shown to the model and the user.
  String relative(String resolved) => _paths.relative(resolved);

  FileSystemEntityType typeOf(String resolved) =>
      FileSystemEntity.typeSync(resolved, followLinks: false);

  bool exists(String resolved) =>
      typeOf(resolved) != FileSystemEntityType.notFound;

  Uint8List read(String resolved, {int maxBytes = maxTextBytes}) =>
      _explained(() {
        final size = FileStat.statSync(resolved).size;
        if (size > maxBytes) {
          throw ToolFailure(
            '${relative(resolved)} is too large (${formatBytes(size)}). Look '
            'for what you need with search_files.',
          );
        }
        return _paths.readRegularFile(resolved, maxBytes: maxBytes);
      });

  /// Reads UTF-8 text, or explains why that is not possible.
  TextFile readText(String resolved) =>
      TextFile.decode(read(resolved)) ??
      (throw ToolFailure('${relative(resolved)} is not a UTF-8 text file.'));

  void write(String resolved, List<int> bytes) =>
      _explained(() => _paths.replaceFile(resolved, bytes));

  Trash get trash => Trash(p.posix.join(_paths.realRoot, trashName));

  void moveToTrash(String resolved, {required DateTime now}) => _explained(() {
    final entity = switch (typeOf(resolved)) {
      FileSystemEntityType.directory => Directory(resolved),
      _ => File(resolved),
    };
    trash.add(entity, now: now, from: relative(resolved));
  });

  /// Moves a file or a directory with everything in it.
  void move(String from, String to) => _explained(() {
    if (p.posix.isWithin(from, to)) {
      throw const ToolFailure('A directory cannot be moved into itself.');
    }
    Directory(p.posix.dirname(to)).createSync(recursive: true);
    // Checked again, because a directory was just created.
    final target = _paths.resolve(to);
    if (exists(target)) throw const ToolFailure('The destination exists.');
    // `File.renameSync` refuses directories, and the other way round.
    final entity = typeOf(from) == FileSystemEntityType.directory
        ? Directory(from)
        : File(from);
    entity.renameSync(target);
  });

  T _explained<T>(T Function() body) {
    try {
      return body();
    } on WorkspacePathException catch (error) {
      throw ToolFailure(error.message);
    } on FileSystemException catch (error) {
      // The system's text has no path in it, which may be outside.
      throw ToolFailure(
        'The file system refused: ${error.osError?.message ?? error.message}.',
      );
    }
  }
}

/// `1.4 MB`, for the model and the user.
String formatBytes(int bytes) => switch (bytes) {
  < 1024 => '$bytes bytes',
  < 1024 * 1024 => '${(bytes / 1024).toStringAsFixed(1)} KB',
  _ => '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB',
};

bool isSameContent(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
