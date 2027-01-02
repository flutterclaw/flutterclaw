import 'dart:io';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../../api/host.dart';
import 'skill_library.dart';

final Logger _log = Logger('fc.skills');

/// Copies of skills in a workspace, where commands find their scripts.
///
/// The skills themselves lie beside the workspace, which is all that a command
/// sees. They are not mounted into the sandbox, because PRoot cannot mount
/// something that only can be read, and no command may change a skill.
///
/// Everybody who can run commands in the workspace can change a copy, also work
/// for a contact. So a copy is never trusted: [place] compares all of it. Agents
/// can share a workspace and have different skills of one name, so each has a
/// folder of its own.
///
/// Synchronous on purpose, so that two conversations never work on a copy at
/// the same time.
final class SkillCopies {
  const SkillCopies(this.workspace, this.agentId);

  /// The hidden folder in a workspace. Searches and backups leave it out.
  static const String folderName = '.skills';

  final String workspace;
  final String agentId;

  String get _root => p.join(workspace, folderName);
  String get _own => p.join(_root, agentId);

  /// Where commands see the copy of the skill [name] of [agentId].
  static String pathOf(String agentId, String name) =>
      '${ShellExecutor.workspacePath}/$folderName/$agentId/$name';

  /// Makes the copy of [skill] the same as the skill, without anything that was
  /// added to it. Returns false when that was not possible.
  bool place(StoredSkill skill) {
    final target = p.join(_own, skill.name);
    final incoming = p.join(_own, '.incoming-${randomHex(4)}');
    try {
      final files = SkillLibrary.contentsOf(skill.directory!);
      for (final folder in [_root, _own]) {
        // It would lead the copies elsewhere.
        if (FileSystemEntity.isLinkSync(folder)) Link(folder).deleteSync();
        Directory(folder).createSync(recursive: true);
      }
      if (_isSame(target, files)) return true;
      for (final MapEntry(key: file, value: bytes) in files.entries) {
        File(p.join(incoming, file))
          ..createSync(recursive: true)
          ..writeAsBytesSync(bytes);
      }
      _delete(target);
      Directory(incoming).renameSync(target);
      return true;
    } on FileSystemException catch (error) {
      _log.warning('Cannot copy a skill to a workspace: ${error.osError}');
      keepOnly((name) => p.basename(incoming) != name);
      return false;
    }
  }

  /// Brings the copy of [skill] up to date if there is one. A conversation that
  /// goes on would run the old scripts.
  void renew(StoredSkill skill) {
    if (!_isThere(p.join(_own, skill.name))) return;
    if (!place(skill)) remove(skill.name);
  }

  void remove(String name) => keepOnly((other) => other != name);

  /// Deletes the copies of all skills that [isKept] does not name, and what a
  /// crash left behind.
  void keepOnly(bool Function(String name) isKept) {
    if (!_isThere(_own)) return;
    try {
      for (final entry in Directory(_own).listSync(followLinks: false)) {
        if (!isKept(p.basename(entry.path))) _delete(entry.path);
      }
    } on FileSystemException catch (error) {
      _log.warning('Cannot delete the copy of a skill: ${error.osError}');
    }
  }

  /// Whether the directory [path] is there without any link on the way.
  bool _isThere(String path) => [_root, _own, path].every(
    (path) =>
        FileSystemEntity.typeSync(path, followLinks: false) ==
        FileSystemEntityType.directory,
  );

  static void _delete(String path) {
    switch (FileSystemEntity.typeSync(path, followLinks: false)) {
      case FileSystemEntityType.notFound:
        break;
      case FileSystemEntityType.directory:
        Directory(path).deleteSync(recursive: true);
      case FileSystemEntityType.link:
        Link(path).deleteSync();
      default:
        File(path).deleteSync();
    }
  }

  /// Whether [path] holds exactly [files]. One more file counts as a change: a
  /// script would load a module that somebody put beside it.
  static bool _isSame(String path, Map<String, Uint8List> files) {
    if (FileSystemEntity.typeSync(path, followLinks: false) !=
        FileSystemEntityType.directory) {
      return false;
    }
    var found = 0;
    final entries = Directory(path)
        .listSync(recursive: true, followLinks: false);
    for (final entry in entries) {
      if (entry is Directory) continue;
      final wanted = files[p.relative(entry.path, from: path)];
      if (entry is! File ||
          wanted == null ||
          entry.statSync().type != FileSystemEntityType.file ||
          entry.lengthSync() != wanted.length ||
          !_isEqual(entry.readAsBytesSync(), wanted)) {
        return false;
      }
      found++;
    }
    return found == files.length;
  }

  static bool _isEqual(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
