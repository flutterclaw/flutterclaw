import 'dart:io';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';

import '../../api/tool.dart';
import '../../kernel/kernel.dart';
import '../policy/session_state.dart';
import '../schema.dart';
import '../text_window.dart';
import '../tool_failure.dart';
import '../tool_traits.dart';
import 'edit/diff.dart';
import 'edit/replace_text.dart';
import 'edit/text_file.dart';
import 'edit/v4a.dart';
import 'syntax_check.dart';
import 'workspace_files.dart';

/// `patch`: find and replace in one file, or a V4A patch over several.
final class PatchTool extends Tool implements NamesPaths {
  PatchTool(this._kernel, this._states);

  final Kernel _kernel;
  final ToolSessionStates _states;

  @override
  final ToolDescriptor descriptor = ToolDescriptor(
    name: 'patch',
    description:
        'Change parts of files; use this instead of sed or awk. Either replace '
        'old_string by new_string in path; small differences in white space '
        'are tolerated. Or send several changes at once in patch, all of which '
        'are made or none:\n*** Begin Patch\n*** Update File: path\n'
        '@@ a line above the change @@\n unchanged line\n-old line\n+new line\n'
        '*** Add File: path\n+content\n*** Delete File: path\n'
        '*** Move File: from -> to\n*** End Patch\nReturns a diff.',
    parameters: schema({
      'path': text('File to change.'),
      'old_string': text(
        'Text to replace. It must occur once, so include surrounding lines, '
        'unless replace_all is set.',
      ),
      'new_string': text('The new text; empty deletes.'),
      'replace_all': flag('Replace every occurrence.', fallback: false),
      'patch': text('A V4A patch, instead of the other arguments.'),
    }),
    toolset: 'files',
    risk: ToolRisk.write,
    isEager: true,
    isParallelSafe: true,
  );

  @override
  List<String>? pathsOf(JsonMap arguments) {
    final patch = arguments.text('patch');
    if (patch == null) return [arguments.str('path') ?? ''];
    try {
      return [
        for (final step in parseV4a(patch)) ...[
          step.path,
          if (step case MoveFile(:final destination)) destination,
          if (step case UpdateFile(:final moveTo?)) moveTo,
        ],
      ];
    } on PatchException {
      return null;
    }
  }

  @override
  ToolActionSummary describe(JsonMap arguments) => ToolActionSummary(
    action: [
      (pathsOf(arguments) ?? const ['several files']).join(', '),
      if (arguments.text('patch') case final patch?)
        '\n${middleCut(patch, 4000)}'
      else ...[
        if (arguments.text('old_string') case final old?)
          '\nOld text:\n${middleCut(old, 2000)}',
        if (arguments.text('new_string') case final replacement?)
          '\nNew text:\n${middleCut(replacement, 2000)}',
      ],
    ].join('\n'),
    explanation: 'Changes files in the workspace.',
    scope: 'files',
    scopeLabel: 'writing files in the workspace',
  );

  @override
  Future<ToolResult> run(JsonMap arguments, ToolContext context) async {
    final patch = arguments.text('patch');
    final path = arguments.text('path');
    final hasReplacement = arguments.text('old_string') != null;
    final files = WorkspaceFiles(context);
    final transaction = _Transaction(
      files,
      _states.of(context.sessionId),
      now: _kernel.now,
    );
    if (patch != null && !hasReplacement) {
      try {
        transaction.plan(parseV4a(patch));
      } on PatchException catch (error) {
        throw ToolFailure('${error.message}\nNo file was changed.');
      }
    } else if (path != null && patch == null) {
      transaction.replace(
        path,
        arguments.str('old_string') ?? '',
        arguments.str('new_string') ?? '',
        replaceAll: arguments.flag('replace_all'),
      );
    } else {
      throw const ToolFailure(
        'Send either path with old_string and new_string, or patch alone.',
      );
    }
    transaction.commit();
    return transaction.report(context.cancel);
  }
}

/// Changes of several files that are computed completely before the first one
/// is written.
final class _Transaction {
  _Transaction(this._files, this._state, {required this.now});

  final WorkspaceFiles _files;
  final ToolSessionState _state;
  final DateTime now;

  /// The planned content by resolved path; null for a file that goes away.
  final Map<String, TextFile?> _planned = {};
  final Map<String, Uint8List?> _original = {};
  final List<String> _notes = [];
  final List<({String from, String to})> _moves = [];
  final Set<String> _binaryTargets = {};
  final List<String> _done = [];
  final List<({String path, String before, String after})> _written = [];

  String _resolve(String path) => _files.resolveForWriting(path);

  /// The content of a file as the earlier steps leave it, or null.
  TextFile? _read(String resolved) {
    if (_planned.containsKey(resolved)) return _planned[resolved];
    final bytes = _load(resolved);
    if (bytes == null) return null;
    return TextFile.decode(bytes) ??
        (throw ToolFailure(
          '${_files.relative(resolved)} is not a UTF-8 text file.',
        ));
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
    _original[target] = bytes;
    _original[resolved] = null;
    _planned[resolved] = null;
    final text = planned ?? (bytes == null ? null : TextFile.decode(bytes));
    if (text == null) {
      _binaryTargets.add(target);
    } else {
      _planned[target] = text;
    }
  }

  /// Makes all changes without a pause, so that no other call can come in
  /// between.
  void commit() {
    final done = _done;
    try {
      _delete(done);
      for (final (:from, :to) in _moves) {
        _files.move(from, to);
        _state.files.forget(from);
        done.add('Moved ${_files.relative(from)} to ${_files.relative(to)}');
      }
      _delete(done);
      for (final MapEntry(key: resolved, value: file) in _planned.entries) {
        final shown = _files.relative(resolved);
        final before = _original[resolved];
        if (file == null) continue;
        final old = before == null ? null : TextFile.decode(before);
        final bytes = file.encode();
        if (before != null && _isSame(before, bytes)) continue;
        final wasKnown = before == null || _state.files.knows(resolved, before);
        _files.write(resolved, bytes);
        if (wasKnown) {
          _state.files.wrote(resolved, bytes);
        } else {
          _state.files.forget(resolved);
        }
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

  /// Says what [commit] did.
  Future<ToolResult> report(CancelToken cancel) async {
    final done = _done;
    for (final (:path, :before, :after) in _written) {
      final problem = await syntaxProblem(
        path,
        after,
        before: before.isEmpty ? null : before,
        cancel: cancel,
      );
      if (problem != null) _notes.add(problem);
    }
    final diff = [
      for (final (:path, :before, :after) in _written)
        unifiedDiff(before, after, path: path),
    ].join('\n');
    return ToolResult(
      text: [
        if (done.isEmpty) 'Nothing had to be changed.' else ...done,
        for (final note in _notes) 'Note: $note',
        if (diff.isNotEmpty) '\n$diff',
      ].join('\n'),
      summary: done.isEmpty ? 'No changes' : done.join(', '),
      data: {if (diff.isNotEmpty) 'diff': diff},
    );
  }

  /// Deletes what is gone at the end. Called before the moves, which may need
  /// the place, and after them, for files that were moved first.
  void _delete(List<String> done) {
    for (final MapEntry(key: resolved, value: file) in _planned.entries) {
      if (file != null ||
          _original[resolved] == null ||
          !_files.exists(resolved)) {
        continue;
      }
      _files.moveToTrash(resolved, now: now);
      _state.files.forget(resolved);
      done.add('Deleted ${_files.relative(resolved)}');
    }
  }

  static bool _isSame(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
