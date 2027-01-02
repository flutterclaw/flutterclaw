import 'dart:io';

import '../../api/principal.dart';
import '../../api/tool.dart';
import '../../kernel/kernel.dart';
import '../../kernel/refuse.dart';
import '../tool_failure.dart';
import 'file_ledger.dart';
import 'workspace_files.dart';

/// Keeps what a file said before the first change of a turn, so that changing a
/// file can be undone and does not have to be asked for.
///
/// What the agent itself has written in the same turn is not kept: nobody has
/// seen it. What somebody else has written in between is.
final class EarlierVersions {
  const EarlierVersions(this._kernel, this._context, this._files, this._ledger);

  static const int maxBytes = 5 * 1024 * 1024;

  final Kernel _kernel;
  final ToolContext _context;
  final WorkspaceFiles _files;
  final FileLedger _ledger;

  /// Keeps [old], which [resolved] says until now. Returns what the model has to
  /// know about it. Throws a [ToolFailure] when there is no way back, and then
  /// nothing may be written.
  ///
  /// [from] is the path the file had before, if the same call moves it.
  String? keep(String resolved, List<int> old, {String? from}) {
    final place = from ?? resolved;
    if (old.isEmpty || _ledger.isOfTurn(_context.turnId, place, old)) {
      return null;
    }
    final shown = _files.relative(place);
    if (old.length > maxBytes) {
      return 'The version of $shown before was too large to be kept.';
    }
    try {
      final name = _files.trash.keepVersion(
        old,
        from: shown,
        now: _kernel.now,
        byRoutine: _isRoutine,
      );
      return name == null
          ? null
          : 'The version of $shown before is kept as '
                '${WorkspaceFiles.trashName}/$name.';
    } on FileSystemException catch (error) {
      final reason = isOutOfSpace(error)
          ? noSpaceLeft
          : 'The file system refused: '
                '${error.osError?.message ?? error.message}.';
      throw ToolFailure(
        '$reason The version of $shown before could not be kept, so nothing '
        'was written.',
      );
    }
  }

  /// Remembers that the agent has written [bytes].
  void wrote(String resolved, List<int> bytes) =>
      _ledger.wroteInTurn(_context.turnId, resolved, bytes);

  /// Whether the call belongs to a routine, also through a subagent.
  bool get _isRoutine {
    final surface = _context.principal.surface;
    if (surface != Surface.subagent) return surface == Surface.scheduled;
    final sessionId = _context.sessionId;
    return sessionId != null &&
        _kernel.store.subagents
                .chainOf(sessionId)
                .lastOrNull
                ?.parentPrincipal
                .surface ==
            Surface.scheduled;
  }
}
