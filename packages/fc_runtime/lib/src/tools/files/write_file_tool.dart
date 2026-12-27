import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';

import '../../api/tool.dart';
import '../policy/session_state.dart';
import '../schema.dart';
import '../text_window.dart';
import '../tool_failure.dart';
import '../tool_traits.dart';
import 'content_type.dart';
import 'edit/diff.dart';
import 'edit/text_file.dart';
import 'syntax_check.dart';
import 'workspace_files.dart';

/// `write_file`: replaces a whole file.
final class WriteFileTool extends Tool
    implements LooksUpCalls, WritesStandingText {
  WriteFileTool(this._states);

  static const int _maxBytes = 10 * 1024 * 1024;

  final ToolSessionStates _states;

  @override
  final ToolDescriptor descriptor = ToolDescriptor(
    name: 'write_file',
    description:
        'Create a file or replace all of its content. Missing directories are '
        "created. Use 'patch' to change a part of a file. An existing file must "
        'have been read completely with read_file before, and not have changed '
        'since; otherwise nothing is written. There is no need to read the '
        'file again afterwards.',
    parameters: schema(
      {
        'path': text('File to write, relative to the workspace.'),
        'content': text('The complete new content.'),
      },
      required: ['path', 'content'],
    ),
    toolset: 'files',
    risk: ToolRisk.write,
    isEager: true,
    isParallelSafe: true,
    pathArguments: const ['path'],
  );

  @override
  ToolActionSummary describe(JsonMap arguments, Phrases say) =>
      ToolActionSummary(
        action: [
          arguments.str('path') ?? '',
          if (arguments.text('content') case final content?)
            '\n${middleCut(content, 4000, say: say)}',
        ].join('\n'),
        explanation: say('Writes a file in the workspace.'),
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
      diff = files.exists(resolved)
          ? unifiedDiff(
              files.readText(resolved).text,
              content.replaceAll('\r\n', '\n'),
              path: path,
              say: context.say,
            )
          : '';
    } on ToolFailure {
      // Running the tool explains what is wrong with it.
      return own;
    }
    return ToolActionSummary(
      action: own.action,
      explanation: diff.isEmpty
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
  Future<ToolResult> run(JsonMap arguments, ToolContext context) async {
    final files = WorkspaceFiles(context);
    final resolved = files.resolveForWriting(arguments.requireStr('path'));
    final content = arguments.requireStr('content');
    final shown = files.relative(resolved);
    final bytes = utf8.encode(content);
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
    String? before;
    final type = files.typeOf(resolved);
    if (type == FileSystemEntityType.directory) {
      throw ToolFailure('$shown is a directory.');
    }
    if (type != FileSystemEntityType.notFound) {
      final old = files.read(resolved);
      if (old.isNotEmpty && !ledger.knows(resolved, old)) {
        throw ToolFailure(
          ledger.knewOtherVersion(resolved, old)
              ? '$shown changed since you read it, so nothing was written. '
                    'Read it again and merge the changes, or use patch.'
              : '$shown exists and you have not read all of it, so nothing was '
                    'written. Read it first, or use patch to change a part.',
        );
      }
      before = looksBinary(old) ? null : TextFile.decode(old)?.text;
    }
    files.write(resolved, bytes);
    ledger.wrote(resolved, bytes);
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
      text:
          '${type == FileSystemEntityType.notFound ? 'Created' : 'Replaced'} $shown '
          '($lines lines, ${formatBytes(bytes.length)}).${problem == null ? '' : '\n$problem'}',
      summary: shown,
      data: withoutNulls({
        'path': shown,
        'created': type == FileSystemEntityType.notFound,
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
