import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';

import '../../api/tool.dart';
import '../../attachments/attachment_place.dart';
import '../pipeline/result_shaper.dart';
import '../pipeline/spill_store.dart';
import '../schema.dart';
import '../text_window.dart';
import '../tool_failure.dart';
import '../tool_traits.dart';
import 'file_search.dart';
import 'workspace_files.dart';

/// `search_files`: text in files, or files by name.
final class SearchFilesTool extends Tool implements HasVariableTrust {
  SearchFilesTool(this._shaper);

  final ResultShaper _shaper;

  @override
  final ToolDescriptor descriptor = ToolDescriptor(
    name: 'search_files',
    description:
        'Search the text of files or find files by name. Use this instead of '
        'grep, find or ls -R. Files ignored by .gitignore are left out.',
    parameters: schema(
      {
        'pattern': text(
          "A regular expression for text, or a glob such as '*.py' for names.",
        ),
        'target': oneOf(
          const ['content', 'files'],
          "'content' looks inside files, 'files' at their names.",
          fallback: 'content',
        ),
        'path': text('Directory or file to search in.', '.'),
        'file_glob': text("Text search only in such files, e.g. '*.py'."),
        'output_mode': oneOf(
          const ['content', 'files_only', 'count'],
          'Text search: matching lines, file names, or numbers per file.',
          fallback: 'content',
        ),
        'context': integer('Lines around each match.', max: 20, fallback: 0),
        'limit': integer('Most results.', max: 500, fallback: 50),
        'offset': integer('Results to skip.', fallback: 0),
        'order': oneOf(
          const ['discovery', 'modified'],
          "Name search: 'modified' lists the newest first.",
          fallback: 'discovery',
        ),
      },
      required: ['pattern'],
    ),
    toolset: 'files',
    isEager: true,
    isParallelSafe: true,
    pathArguments: const ['path'],
  );

  @override
  bool returnsUntrustedText(JsonMap arguments, ToolResult result) =>
      SpillStore.isUntrustedPath(arguments.str('path')?.trim() ?? '') ||
      result.text.contains('$attachmentsFolder/');

  @override
  ToolActionSummary describe(JsonMap arguments, Phrases say) =>
      ToolActionSummary(
        action: arguments.str('pattern') ?? '',
        explanation: say('Searches the workspace.'),
      );

  @override
  Future<ToolResult> run(JsonMap arguments, ToolContext context) async {
    final pattern = arguments.requireStr('pattern');
    if (pattern.isEmpty) throw const ToolFailure('The pattern is empty.');
    final path = arguments.text('path')?.trim() ?? '.';
    if (SpillStore.isSpillPath(path)) {
      return _inSavedResult(pattern, path, arguments, context);
    }
    final files = WorkspaceFiles(context);
    final start = files.resolve(path);
    if (!files.exists(start)) {
      throw ToolFailure('${files.relative(start)} does not exist.');
    }
    final isNameSearch = arguments.str('target') == 'files';
    final offset = (arguments.integer('offset') ?? 0).clamp(0, 1 << 30);
    final limit = (arguments.integer('limit') ?? 50).clamp(1, 500);
    final result = await searchFiles(
      SearchRequest(
        root: files.resolve('.'),
        start: start,
        pattern: pattern,
        isNameSearch: isNameSearch,
        fileGlob: arguments.text('file_glob'),
        context: (arguments.integer('context') ?? 0).clamp(0, 20),
        output: switch (arguments.str('output_mode')) {
          'files_only' => SearchOutput.files,
          'count' => SearchOutput.count,
          _ => SearchOutput.content,
        },
        newestFirst: arguments.str('order') == 'modified',
        offset: offset,
        limit: limit,
      ),
      cancel: context.cancel,
    );
    if (result.problem case final problem?) throw ToolFailure(problem);
    if (result.total == 0) {
      return ToolResult(
        text:
            'No matches for "${oneLine(pattern, 200)}" in '
            '${files.relative(start)}.'
            '${result.isPartial ? ' Not everything was searched.' : ''}',
        summary: context.say('Nothing found'),
      );
    }
    if (result.lines.isEmpty) {
      return ToolResult(text: 'There are only ${result.total} results.');
    }
    final shown = offset + limit;
    final notes = [
      if (result.total > shown)
        'Showing ${offset + 1} to $shown of ${result.isPartial ? 'at least ' : ''}'
            '${result.total}. Go on with offset=$shown or narrow the search.',
      if (result.isPartial && result.total <= shown)
        'The search stopped at a limit; there may be more.',
    ];
    return ToolResult(
      text: [...result.lines, if (notes.isNotEmpty) '', ...notes].join('\n'),
      summary: context.say('Found: {count}', {'count': result.total}),
    );
  }

  /// Copies the saved result to a private directory, because the search only
  /// knows files. The copy is deleted right after.
  Future<ToolResult> _inSavedResult(
    String pattern,
    String path,
    JsonMap arguments,
    ToolContext context,
  ) async {
    final bytes = _shaper.spill.read(path, sessionId: context.sessionId);
    if (bytes == null) {
      throw const ToolFailure(
        'This saved result does not exist or was deleted after a day.',
      );
    }
    final directory = Directory.systemTemp.createTempSync('fc-search');
    try {
      final file = File('${directory.path}/result')..writeAsBytesSync(bytes);
      final offset = (arguments.integer('offset') ?? 0).clamp(0, 1 << 30);
      final result = await searchFiles(
        SearchRequest(
          root: directory.path,
          start: file.path,
          pattern: pattern,
          isNameSearch: false,
          context: (arguments.integer('context') ?? 0).clamp(0, 20),
          offset: offset,
          limit: (arguments.integer('limit') ?? 50).clamp(1, 500),
        ),
        cancel: context.cancel,
      );
      if (result.problem case final problem?) throw ToolFailure(problem);
      return ToolResult(
        text: result.lines.isEmpty
            ? 'No matches in $path.'
            : const LineSplitter()
                  .convert(result.lines.join('\n'))
                  .map(
                    (line) =>
                        line.replaceFirst(RegExp('^result(?=[:-])'), path),
                  )
                  .join('\n'),
        summary: context.say('Found: {count}', {'count': result.total}),
      );
    } finally {
      directory.deleteSync(recursive: true);
    }
  }
}
