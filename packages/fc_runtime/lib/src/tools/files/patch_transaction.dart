import 'dart:io';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart' show Phrases;
import 'package:path/path.dart' as p;

import '../../api/tool.dart';
import '../policy/session_state.dart';
import '../tool_failure.dart';
import 'earlier_versions.dart';
import 'edit/diff.dart';
import 'edit/replace_text.dart';
import 'edit/text_file.dart';
import 'edit/v4a.dart';
import 'not_plain_text.dart';
import 'syntax_check.dart';
import 'task_list.dart';
import 'workspace_files.dart';

/// Changes of several files that are computed completely before the first one
/// is written.
final class PatchTransaction {
  PatchTransaction(
    this._files,
    this._state,
    this._versions, {
    required this.now,
    this.callId,
  });

  final WorkspaceFiles _files;
  final ToolSessionState _state;
  final EarlierVersions _versions;
  final DateTime now;
  final String? callId;

  /// The planned content by resolved path; null for a file that goes away.
  final Map<String, TextFile?> _planned = {};
  final Map<String, Uint8List?> _original = {};
  final List<String> _notes = [];
  final List<({String from, String to})> _moves = [];

  /// Where the files that are moved were at the beginning.
  final Map<String, String> _cameFrom = {};
  final Set<String> _binaryTargets = {};

  /// The files that are deleted to make room for one that is moved there.
  final Map<String, Uint8List> _madeRoom = {};
  final List<String> _done = [];

  /// The paths [commit] changed.
  final Set<String> _touched = {};
  final List<({String path, String before, String after})> _written = [];

  String _resolve(String path) => _files.resolveForWriting(path);

  /// The content of a file as the earlier steps leave it, or null.
  TextFile? _read(String resolved) {
    if (_planned.containsKey(resolved)) return _planned[resolved];
    final bytes = _load(resolved);
    if (bytes == null) return null;
    final shown = _files.relative(resolved);
    return TextFile.decode(bytes) ??
        (throw ToolFailure(
          whyNotEditable(shown, bytes) ?? '$shown is not a UTF-8 text file.',
        ));
  }

  /// Refuses plans that end with text under the name of another kind of file.
  /// Not for one that is only put elsewhere: banks name tables of text `.xls`,
  /// and Excel opens them.
  void _checkNames() {
    for (final MapEntry(key: resolved, value: file) in _planned.entries) {
      if (file == null || _isOnlyMoved(resolved, file)) continue;
      if (whyNotAsText(_files.relative(resolved), file.text)
          case final reason?) {
        throw ToolFailure(reason);
      }
    }
  }

  bool _isOnlyMoved(String resolved, TextFile file) {
    final before = _original[resolved];
    final from = _cameFrom[resolved];
    return before != null &&
        from != null &&
        p.posix.extension(from) == p.posix.extension(resolved) &&
        isSameContent(before, file.encode());
  }

  Uint8List? _load(String resolved) => _original.putIfAbsent(
    resolved,
    () => switch (_files.typeOf(resolved)) {
      FileSystemEntityType.notFound => null,
      FileSystemEntityType.directory => throw ToolFailure(
        '${_files.relative(resolved)} is a directory.',
      ),
      _ => _files.read(resolved),
    },
  );

  bool _exists(String resolved) =>
      _binaryTargets.contains(resolved) ||
      (_planned.containsKey(resolved)
          ? _planned[resolved] != null
          : _files.exists(resolved));

  void replace(
    String path,
    String oldText,
    String newText, {
    required bool replaceAll,
  }) {
    final resolved = _resolve(path);
    final shown = _files.relative(resolved);
    final file = _read(resolved);
    if (file == null) {
      throw ToolFailure('$shown does not exist. Use write_file to create it.');
    }
    final outcome = replaceText(
      file.text,
      oldText.replaceAll('\r\n', '\n'),
      newText.replaceAll('\r\n', '\n'),
      replaceAll: replaceAll,
    );
    switch (outcome) {
      case Replaced(:final edits, :final notes):
        _planned[resolved] = file.apply(edits);
        _notes.addAll(notes);
        _checkNames();
      case AlreadyReplaced():
        _notes.add('$shown already has the new text, so nothing was changed.');
      case NotReplaced(:final reason):
        final isStale = _state.files.knewOtherVersion(
          resolved,
          _original[resolved]!,
        );
        throw ToolFailure(
          '$reason${isStale ? '\n$shown changed since you read it.' : ''}',
        );
    }
  }

  void plan(List<PatchStep> steps) {
    for (final step in steps) {
      final resolved = _resolve(step.path);
      final shown = _files.relative(resolved);
      switch (step) {
        case AddFile(:final text):
          if (_exists(resolved)) {
            throw PatchException('$shown exists already. Update it instead.');
          }
          _planned[resolved] = TextFile.of(text);
        case DeleteFile():
          if (!_exists(resolved)) {
            throw PatchException('$shown does not exist.');
          }
          _load(resolved);
          _planned[resolved] = null;
        case MoveFile(:final destination):
          _move(resolved, shown, destination);
        case UpdateFile(:final hunks, :final moveTo):
          final file = _read(resolved);
          if (file == null) throw PatchException('$shown does not exist.');
          _planned[resolved] = applyHunks(
            file,
            hunks,
            path: shown,
            onNote: _notes.add,
          );
          if (moveTo != null) _move(resolved, shown, moveTo);
      }
    }
    _checkNames();
  }

  void _move(String resolved, String shown, String destination) {
    if (!_exists(resolved)) throw PatchException('$shown does not exist.');
    final target = _resolve(destination);
    if (_exists(target)) {
      throw PatchException('${_files.relative(target)} exists already.');
    }
    if (_files.typeOf(resolved) == FileSystemEntityType.directory) {
      _moves.add((from: resolved, to: target));
      return;
    }
    // The bytes on disk are renamed and later changes written over them, so
    // files that are not text can be moved too.
    final bytes = _load(resolved);
    final planned = _planned[resolved];
    if (bytes != null) _moves.add((from: resolved, to: target));
    if (_original[target] case final gone? when _files.exists(target)) {
      _madeRoom[target] = gone;
      _planned.remove(target);
    }
    _original[target] = bytes;
    _cameFrom[target] = _cameFrom[resolved] ?? resolved;
    _original[resolved] = null;
    _planned[resolved] = null;
    final text = planned ?? (bytes == null ? null : TextFile.decode(bytes));
    if (text == null) {
      _binaryTargets.add(target);
    } else {
      _planned[target] = text;
    }
  }

  /// Whether [commit] does nothing to the instructions of the agent but take
  /// tasks out of its list or tick them off.
  bool get onlyTicksOff {
    if (_moves.any((it) => _files.areInstructions([it.from, it.to]))) {
      return false;
    }
    for (final MapEntry(key: resolved, value: file) in _planned.entries) {
      if (!_files.areInstructions([resolved])) continue;
      final bytes = _original[resolved];
      final before = bytes == null ? null : TextFile.decode(bytes)?.text;
      if (file == null ||
          before == null ||
          !_files.isTaskList(resolved) ||
          !isTickedOff(before, file.text)) {
        return false;
      }
    }
    return true;
  }

  /// What [commit] would do: the paths, and the changes in the format of git.
  /// Empty when nothing has to be changed.
  ({String paths, String diff}) preview(Phrases say) {
    final paths = <String>{};
    final parts = <String>[];
    _madeRoom.forEach((resolved, bytes) {
      final shown = _files.relative(resolved);
      final before = TextFile.decode(bytes)?.text;
      parts.addAll([
        'deleted file $shown',
        if (before != null && before.isNotEmpty)
          unifiedDiff(before, '', path: shown, say: say),
      ]);
    });
    for (final (:from, :to) in _moves) {
      final (old, now) = (_files.relative(from), _files.relative(to));
      paths.addAll([old, now]);
      parts.add('rename from $old\nrename to $now');
    }
    for (final MapEntry(key: resolved, value: file) in _planned.entries) {
      final bytes = _original[resolved];
      if (bytes == null && file == null) continue;
      final shown = _files.relative(resolved);
      final before = bytes == null ? '' : TextFile.decode(bytes)?.text;
      if (file == null) parts.add('deleted file $shown');
      final diff = before == null
          ? ''
          : unifiedDiff(before, file?.text ?? '', path: shown, say: say);
      if (file == null || diff.isNotEmpty) paths.add(shown);
      if (diff.isNotEmpty) parts.add(diff);
    }
    return (paths: paths.join(', '), diff: parts.join('\n'));
  }

  /// Makes all changes without a pause, so that no other call can come in
  /// between.
  void commit() {
    final done = _done;
    try {
      _keepVersions();
      _madeRoom.keys.forEach(_throwAway);
      _delete();
      for (final (:from, :to) in _moves) {
        _files.move(from, to);
        _state.files.forget(from);
        _touched.add(_files.relative(to));
        done.add('Moved ${_files.relative(from)} to ${_files.relative(to)}');
      }
      _delete();
      for (final MapEntry(key: resolved, value: file) in _planned.entries) {
        final shown = _files.relative(resolved);
        final before = _original[resolved];
        if (file == null) continue;
        final old = before == null ? null : TextFile.decode(before);
        final bytes = file.encode();
        if (before != null && isSameContent(before, bytes)) continue;
        final wasKnown = before == null || _state.files.knows(resolved, before);
        _files.write(resolved, bytes);
        _versions.wrote(resolved, bytes);
        if (wasKnown) {
          _state.files.wrote(
            resolved,
            bytes,
            callId: callId,
            isChange: before != null,
          );
        } else {
          _state.files.forget(resolved);
        }
        _touched.add(shown);
        done.add('${before == null ? 'Created' : 'Changed'} $shown');
        _written.add((path: shown, before: old?.text ?? '', after: file.text));
      }
    } on ToolFailure catch (failure) {
      throw ToolFailure(
        '${failure.message}'
        '${done.isEmpty ? ' No file was changed.' : ' Already done: ${done.join('; ')}.'}',
        wasExecuted: done.isNotEmpty,
      );
    }
  }

  /// Before the first change, so that nothing has changed when it fails.
  void _keepVersions() {
    for (final MapEntry(key: resolved, value: file) in _planned.entries) {
      final before = _original[resolved];
      if (file == null || before == null) continue;
      if (isSameContent(before, file.encode())) continue;
      final kept = _versions.keep(resolved, before, from: _cameFrom[resolved]);
      if (kept != null) _notes.add(kept);
    }
  }

  /// Says what [commit] did.
  Future<ToolResult> report(ToolContext context) async {
    final done = _done;
    for (final (:path, :before, :after) in _written) {
      final problem = await syntaxProblem(
        path,
        after,
        before: before.isEmpty ? null : before,
        cancel: context.cancel,
      );
      if (problem != null) _notes.add(problem);
    }
    final diff = [
      for (final (:path, :before, :after) in _written)
        unifiedDiff(before, after, path: path, say: context.say),
    ].join('\n');
    return ToolResult(
      text: [
        if (done.isEmpty) 'Nothing had to be changed.' else ...done,
        for (final note in _notes) 'Note: $note',
        if (diff.isNotEmpty) '\n$diff',
      ].join('\n'),
      summary: _touched.isEmpty
          ? context.say('No changes')
          : context.say('Changed: {names}', {'names': _touched.join(', ')}),
      data: {if (diff.isNotEmpty) 'diff': diff},
    );
  }

  /// Deletes what is gone at the end. Called before the moves, which may need
  /// the place, and after them, for files that were moved first.
  void _delete() {
    for (final MapEntry(key: resolved, value: file) in _planned.entries) {
      if (file == null &&
          _original[resolved] != null &&
          _files.exists(resolved)) {
        _throwAway(resolved);
      }
    }
  }

  void _throwAway(String resolved) {
    _files.moveToTrash(resolved, now: now);
    _state.files.forget(resolved);
    _touched.add(_files.relative(resolved));
    _done.add('Deleted ${_files.relative(resolved)}');
  }
}
