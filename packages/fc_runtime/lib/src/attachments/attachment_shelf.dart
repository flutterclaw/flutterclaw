import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../kernel/kernel.dart';
import '../tools/files/workspace_path.dart';
import 'attachment_place.dart';

final Logger _log = Logger('fc.attachments');

/// Puts the files of messages into the workspace, where every tool and the
/// sandbox can open them.
///
/// The original stays in `media/`; the workspace gets a copy, because what works
/// there may change it. A copy nobody changed is worth nothing by itself: it is
/// deleted after a while and comes back when a tool names it.
final class AttachmentShelf {
  const AttachmentShelf(this._kernel);

  /// Larger files are copied only when a tool names them, so that a long video
  /// does not take its space twice for nothing.
  static const int maxEagerBytes = 25 * 1024 * 1024;

  static const Duration _keepCopies = Duration(days: 30);

  final Kernel _kernel;

  /// Copies [file] into [workspace]. A changed version of it that is already
  /// there is moved aside: who sends a file again means what they sent.
  ///
  /// A failure is only logged. The message can be answered without the copy, and
  /// [restoreNamed] tries again.
  Future<void> place(
    MediaPart file, {
    required String workspace,
    required CancelToken cancel,
  }) async {
    if (file.blob.bytes > maxEagerBytes) return;
    try {
      await _copy(file, workspace, cancel, replacesChanged: true);
    } on FileSystemException catch (error) {
      _log.warning(
        'An attachment was not copied: ${error.osError?.message ?? error.message}',
      );
    } on WorkspacePathException catch (error) {
      _log.warning('An attachment was not copied: ${error.message}');
    }
  }

  /// Brings back the attachments that [arguments] of a tool name and that are
  /// no longer in [workspace], or never were. Only those of conversations with
  /// [agentId]: another agent has its own.
  Future<void> restoreNamed(
    JsonMap arguments, {
    required String agentId,
    required String workspace,
    required CancelToken cancel,
  }) async {
    final text = jsonEncode(arguments);
    if (text.length > 200000) return; // The content of a file, not its name.
    final tried = <String>{};
    for (final match in attachmentName.allMatches(text)) {
      final place = '$attachmentsFolder/${match[1]}';
      if (!tried.add(place) || tried.length > 20) continue;
      try {
        final paths = WorkspacePaths(workspace);
        if (_exists(paths.resolve(place))) continue;
        final file = _kernel.store.messages
            .mediaOfAgent(agentId, hashPrefix: match[2]!)
            .where((file) => attachmentPlace(file) == place)
            .firstOrNull;
        if (file == null) continue;
        await _copy(file, workspace, cancel, replacesChanged: false);
      } on FileSystemException catch (error) {
        // The tool will say that the file is not there.
        _log.warning(
          'An attachment could not be brought back: '
          '${error.osError?.message ?? error.message}',
        );
      } on WorkspacePathException catch (error) {
        _log.fine('Not a path of an attachment: ${error.message}');
      }
    }
  }

  Future<void> _copy(
    MediaPart file,
    String workspace,
    CancelToken cancel, {
    required bool replacesChanged,
  }) async {
    final paths = WorkspacePaths(workspace);
    final place = attachmentPlace(file);
    final target = paths.resolve(place);
    if (_exists(target)) {
      if (!replacesChanged || await _isUnchanged(target, file.blob)) return;
      cancel.throwIfCancelled();
      File(target).renameSync(_freeNameFor(target));
    }
    final folder = Directory(p.posix.dirname(target))
      ..createSync(recursive: true);
    final temporary = File(
      p.posix.join(folder.path, '.fc-copy-${randomHex(4)}.tmp'),
    );
    try {
      await cancel.race(File(file.blob.path).copy(temporary.path));
      // Looked at again: a command in the sandbox could have made a link here.
      if (paths.resolve(place) != target) return;
      // Some systems copy the time as well.
      temporary
        ..setLastModifiedSync(_kernel.now)
        ..renameSync(target);
    } finally {
      if (temporary.existsSync()) temporary.deleteSync();
    }
  }

  static bool _exists(String path) =>
      FileSystemEntity.typeSync(path, followLinks: false) !=
      FileSystemEntityType.notFound;

  static Future<bool> _isUnchanged(String path, BlobRef blob) async {
    final file = File(path);
    if (!file.existsSync() || file.lengthSync() != blob.bytes) return false;
    return '${await sha256.bind(file.openRead()).first}' == blob.sha256;
  }

  /// `report-1f0c9a2b-changed.txt`, or with a number behind it.
  static String _freeNameFor(String path) {
    final extension = p.posix.extension(path);
    final base = path.substring(0, path.length - extension.length);
    for (var n = 1; ; n++) {
      final name = '$base-changed${n == 1 ? '' : '-$n'}$extension';
      if (!_exists(name)) return name;
    }
  }

  /// Deletes copies nobody changed for 30 days that are still what was sent.
  /// Everything else in the folder belongs to the user and the agent. Called by
  /// the housekeeping.
  Future<void> cleanUp() async {
    for (final agent in _kernel.agents.all) {
      for (final workspace in {
        agent.workspace,
        for (final path in _kernel.store.sessions.workspacesOf(agent.id))
          if (p.isWithin(agent.workspace, path)) path,
      }) {
        await _cleanUpFolder(p.join(workspace, attachmentsFolder));
      }
    }
  }

  Future<void> _cleanUpFolder(String path) async {
    final folder = Directory(path);
    // A link could lead anywhere.
    if (FileSystemEntity.typeSync(folder.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      return;
    }
    for (final entry in folder.listSync(followLinks: false)) {
      if (entry is! File) continue;
      final name = p.basename(entry.path);
      final age = _kernel.now.difference(entry.statSync().modified);
      final isLeftover = name.startsWith('.fc-copy-');
      if (age < (isLeftover ? const Duration(days: 1) : _keepCopies)) {
        continue;
      }
      if (isLeftover || await _isWhatWasSent(entry, name)) {
        entry.deleteSync();
      }
    }
  }

  /// The name of a copy tells its content.
  static Future<bool> _isWhatWasSent(File file, String name) async {
    final match = attachmentName.matchAsPrefix(name);
    if (match == null || match[1] != name) return false;
    final hash = '${await sha256.bind(file.openRead()).first}';
    return hash.startsWith(match[2]!);
  }
}
