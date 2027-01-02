import 'dart:convert';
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
import 'content_type.dart';
import 'earlier_versions.dart';
import 'edit/diff.dart';
import 'edit/replace_text.dart';
import 'edit/text_file.dart';
import 'not_plain_text.dart';
import 'syntax_check.dart';
import 'task_list.dart';
import 'text_decoding.dart';
import 'workspace_files.dart';

/// `write_file`: replaces a whole file, or adds to its end.
final class WriteFileTool extends Tool
    implements LooksUpCalls, WritesStandingText, TicksOffTasks {
  WriteFileTool(this._kernel, this._states);

  static const int _maxBytes = 10 * 1024 * 1024;

  final Kernel _kernel;
  final ToolSessionStates _states;

  @override
  final ToolDescriptor descriptor = ToolDescriptor(
    name: 'write_file',
    description:
        'Create a file or replace all of its content. Missing directories are '
        "created. Use 'patch' to change a part of a file. With append the "
        'content is added on new lines at the end, as for a log, and nothing '
        'has to be read. Otherwise an existing file must have been read '
        'completely with read_file before, and not have changed since, or '
        'nothing is written. There is no need to read the file again '
        'afterwards. What a file said before you changed it with write_file or '
        'patch is kept in .trash for up to 30 days.',
    parameters: schema(
      {
        'path': text('File to write, relative to the workspace.'),
        'content': text('The complete new content, or what to append.'),
        'append': flag('Add to the end and keep what is there.'),
      },
      required: ['path', 'content'],
    ),
    toolset: 'files',
    risk: ToolRisk.write,
    isEager: true,
    isParallelSafe: true,
    pathArguments: const ['path'],
  );

  static bool _appends(JsonMap arguments) => arguments.flag('append');

  @override
  ToolActionSummary describe(JsonMap arguments, Phrases say) =>
      ToolActionSummary(
        action: [
          arguments.str('path') ?? '',
          if (arguments.text('content') case final content?)
            '\n${middleCut(content, 4000, say: say)}',
        ].join('\n'),
        explanation: _appends(arguments)
            ? say('Adds to the end of a file in the workspace.')
            : say('Writes a file in the workspace.'),
        scope: 'files',
        scopeLabel: say('writing files in the workspace'),
        facts: ActionFacts(
          path: arguments.str('path'),
          content: arguments.text('content'),
        ),
      );

  @override
  bool get looksUpScope => false;

  @override
  Future<ToolActionSummary> lookUp(
    JsonMap arguments,
    ToolContext context,
  ) async {
    final own = describe(arguments, context.say);
    final content = arguments.str('content') ?? '';
    final files = WorkspaceFiles(context);
    final String path;
    final String diff;
    try {
      final resolved = files.resolveForWriting(arguments.str('path') ?? '');
      path = files.relative(resolved);
      if (whyNotAsText(path, content) case final obstacle?) {
        return ToolActionSummary(
          action: own.action,
          explanation: own.explanation,
          obstacle: obstacle,
        );
      }
      if (files.exists(resolved)) {
        final before = files.readText(resolved);
        diff = unifiedDiff(
          before.text,
          _appends(arguments)
              ? _added(before, content).text
              : content.replaceAll('\r\n', '\n'),
          path: path,
          say: context.say,
        );
      } else {
        diff = '';
      }
    } on ToolFailure {
      // Running the tool explains what is wrong with it.
      return own;
    }
    return ToolActionSummary(
      action: own.action,
      explanation: diff.isEmpty || _appends(arguments)
          ? own.explanation
          : context.say('Replaces a file in the workspace.'),
      scope: own.scope,
      scopeLabel: own.scopeLabel,
      facts: ActionFacts(
        path: path,
        content: own.facts.content,
        diff: diff.isEmpty ? null : diff,
      ),
    );
  }

  @override
  bool writesStandingText(JsonMap arguments, ToolContext context) =>
      WorkspaceFiles(context).areInstructions([arguments.str('path') ?? '']);

  @override
  bool onlyTicksOff(JsonMap arguments, ToolContext context) {
    final files = WorkspaceFiles(context);
    try {
      final resolved = files.resolveForWriting(arguments.str('path') ?? '');
      return !_appends(arguments) &&
          files.isTaskList(resolved) &&
          files.exists(resolved) &&
          isTickedOff(
            files.readText(resolved).text,
            arguments.str('content') ?? '',
          );
    } on ToolFailure {
      return false;
    }
  }

  @override
  Future<ToolResult> run(JsonMap arguments, ToolContext context) async {
    final files = WorkspaceFiles(context);
    final resolved = files.resolveForWriting(arguments.requireStr('path'));
    final content = arguments.requireStr('content');
    final shown = files.relative(resolved);
    if (whyNotAsText(shown, content) case final reason?) {
      throw ToolFailure(reason);
    }
    if (_appends(arguments) && files.exists(resolved)) {
      return _append(files, resolved, content, context);
    }
    var bytes = utf8.encode(content);
    if (bytes.length > _maxBytes) {
      throw const ToolFailure('The content is too large for one file.');
    }
    if (_looksNumbered(content)) {
      throw const ToolFailure(
        'The content has the line numbers of read_file ("N|") in front of '
        'every line. Send the text without them.',
      );
    }
    final ledger = _states.of(context.sessionId).files;
    final versions = EarlierVersions(_kernel, context, files, ledger);
    String? before;
    String? kept;
    String? stored;
    final type = files.typeOf(resolved);
    if (type == FileSystemEntityType.directory) {
      throw ToolFailure('$shown is a directory.');
    }
    if (type != FileSystemEntityType.notFound) {
      final old = files.read(resolved);
      if (old.isNotEmpty && !ledger.knows(resolved, old)) {
        // Nobody can read these completely, so asking for it would go on for
        // ever.
        if (whyNotEditable(shown, old) case final reason?) {
          throw ToolFailure(reason);
        }
        throw ToolFailure(
          ledger.knewOtherVersion(resolved, old)
              ? '$shown changed since you read it, so nothing was written. '
                    'Read it again and merge the changes, or use patch.'
              : '$shown exists and you have not read all of it, so nothing was '
                    'written. ${_howToRead(ledger.nextToRead(resolved, old))}, '
                    'or use patch to change a part.',
        );
      }
      if (_wantsMark(resolved, old, content)) {
        bytes = utf8.encode('\ufeff$content');
        if (TextFile.decode(old) == null) {
          stored =
              'It is stored as UTF-8 with a byte order mark now, so that Excel '
              'shows every letter.';
        }
      }
      before = looksBinary(old) ? null : TextFile.decode(old)?.text;
      if (!isSameContent(old, bytes)) kept = versions.keep(resolved, old);
    }
    files.write(resolved, bytes);
    versions.wrote(resolved, bytes);
    ledger.wrote(resolved, bytes, callId: context.callId);
    final diff = before == null
        ? ''
        : unifiedDiff(
            before,
            content.replaceAll('\r\n', '\n'),
            path: shown,
            say: context.say,
          );
    final problem = await syntaxProblem(
      shown,
      content,
      before: before,
      cancel: context.cancel,
    );
    final lines = content.isEmpty ? 0 : '\n'.allMatches(content).length + 1;
    return ToolResult(
      text: [
        '${type == FileSystemEntityType.notFound ? 'Created' : 'Replaced'} $shown '
            '($lines lines, ${formatBytes(bytes.length)}).',
        ?stored,
        ?kept,
        ?problem,
      ].join('\n'),
      summary: shown,
      data: withoutNulls({
        'path': shown,
        'created': type == FileSystemEntityType.notFound,
        'diff': diff.isEmpty ? null : diff,
      }),
    );
  }

  /// Whether [content], the new text of a table that was [old], needs a mark.
  /// Excel takes a table without one for text in the encoding of its country,
  /// and shows two wrong characters for each accent. One that was not UTF-8, or
  /// has the mark already, comes from such a program.
  static bool _wantsMark(String path, Uint8List old, String content) {
    final name = path.toLowerCase();
    if (!name.endsWith('.csv') && !name.endsWith('.tsv')) return false;
    if (content.startsWith('\ufeff')) return false;
    final hasMark =
        old.length > 2 && old[0] == 0xef && old[1] == 0xbb && old[2] == 0xbf;
    return hasMark || (decodeText(old)?.encoding ?? 'UTF-8') != 'UTF-8';
  }

  static String _howToRead(({int line, int column})? next) => switch (next) {
    null => 'Read it first',
    (:final line, column: 1) => 'Read on with offset=$line',
    (:final line, :final column) => 'Read on with offset=$line, column=$column',
  };

  /// [content] at the end of [file], on lines of its own.
  static TextFile _added(TextFile file, String content) {
    final end = file.text.length;
    final gap = end == 0 || file.text.endsWith('\n') ? '' : '\n';
    return file.apply([
      TextEdit(end, end, '$gap${content.replaceAll('\r\n', '\n')}'),
    ]);
  }

  Future<ToolResult> _append(
    WorkspaceFiles files,
    String resolved,
    String content,
    ToolContext context,
  ) async {
    final shown = files.relative(resolved);
    if (files.typeOf(resolved) == FileSystemEntityType.directory) {
      throw ToolFailure('$shown is a directory.');
    }
    final old = files.read(resolved);
    final before =
        TextFile.decode(old) ??
        (throw ToolFailure(
          whyNotEditable(shown, old) ?? '$shown is not a UTF-8 text file.',
        ));
    final after = _added(before, content);
    final bytes = after.encode();
    if (bytes.length > _maxBytes) {
      throw ToolFailure('$shown would become too large. Go on in a new file.');
    }
    final ledger = _states.of(context.sessionId).files;
    // Whoever has not read the beginning must not replace it later.
    final isKnown = old.isEmpty || ledger.knows(resolved, old);
    files.write(resolved, bytes);
    if (isKnown) {
      ledger.wrote(resolved, bytes, callId: context.callId, isChange: true);
    }
    final diff = unifiedDiff(
      before.text,
      after.text,
      path: shown,
      say: context.say,
    );
    final problem = await syntaxProblem(
      shown,
      after.text,
      before: before.text,
      cancel: context.cancel,
    );
    return ToolResult(
      text: [
        'Added to the end of $shown (${formatBytes(bytes.length)} now).',
        ?problem,
      ].join('\n'),
      summary: shown,
      data: withoutNulls({
        'path': shown,
        'created': false,
        'diff': diff.isEmpty ? null : diff,
      }),
    );
  }

  /// A read_file result sent back as content: three or more lines, all with
  /// consecutive numbers.
  static bool _looksNumbered(String content) {
    var expected = 0;
    var count = 0;
    for (final line in const LineSplitter().convert(content)) {
      final match = RegExp(r'^(\d+)\|').firstMatch(line);
      if (match == null) return false;
      final number = int.tryParse(match[1]!);
      if (number == null || (count > 0 && number != expected)) return false;
      expected = number + 1;
      count++;
    }
    return count >= 3;
  }
}
