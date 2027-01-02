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
          "A regular expression for text, or a glob such as '*.py' for names. "
          'In text, upper and lower case differ; begin with (?i) to ignore '
          'that.',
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
      // Only searched when it is named, and then versions of attachments too.
      WorkspaceFiles.isInTrash(arguments.str('path') ?? '') ||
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
    final shown = files.relative(start);
    return _search(
      SearchRequest(
        root: files.resolve('.'),
        start: start,
        pattern: pattern,
        isNameSearch: isNameSearch,
        fileGlob: arguments.text('file_glob'),
        context: _contextOf(arguments),
        output: switch (arguments.str('output_mode')) {
          'files_only' => SearchOutput.files,
          'count' => SearchOutput.count,
          _ => SearchOutput.content,
        },
        newestFirst: arguments.str('order') == 'modified',
        offset: _offsetOf(arguments),
        limit: _limitOf(arguments),
      ),
      context,
      place: shown == '.' ? 'the workspace' : shown,
      isFile: files.typeOf(start) == FileSystemEntityType.file,
    );
  }

  static int _contextOf(JsonMap arguments) =>
      (arguments.integer('context') ?? 0).clamp(0, 20);

  static int _offsetOf(JsonMap arguments) =>
      (arguments.integer('offset') ?? 0).clamp(0, 1 << 30);

  static int _limitOf(JsonMap arguments) =>
      (arguments.integer('limit') ?? 50).clamp(1, 500);

  /// Searches [place], which is a single file or a directory.
  static Future<ToolResult> _search(
    SearchRequest request,
    ToolContext context, {
    required String place,
    required bool isFile,
  }) async {
    final result = await searchFiles(request, cancel: context.cancel);
    if (result.problem case final problem?) throw ToolFailure(problem);
    if (isFile && result.total == 0 && result.skipped.isNotEmpty) {
      throw ToolFailure(_whyNot(place, result.skipped.single));
    }
    final leftOut = _leftOut(result);
    if (result.total == 0) {
      return ToolResult(
        text: [
          'No matches for "${oneLine(request.pattern, 200)}" in $place.'
              '${result.isPartial ? ' Not everything was searched.' : ''}',
          ?result.hint,
          ...leftOut,
        ].join('\n'),
        summary: context.say('Nothing found'),
      );
    }
    if (result.lines.isEmpty) {
      return ToolResult(text: 'There are only ${result.total} results.');
    }
    final shown = request.offset + request.limit;
    final notes = [
      if (result.total > shown)
        'Showing ${request.offset + 1} to $shown of '
            '${result.isPartial ? 'at least ' : ''}${result.total}. Go on with '
            'offset=$shown or narrow the search.',
      if (result.isPartial && result.total <= shown)
        'The search stopped at a limit; there may be more.',
      ...leftOut,
    ];
    return ToolResult(
      text: [...result.lines, if (notes.isNotEmpty) '', ...notes].join('\n'),
      summary: context.say('Found: {count}', {'count': result.total}),
    );
  }

  static String _whyNot(String path, SkippedFile file) => switch (file.reason) {
    NoLines.tooLarge =>
      '$path is too large to be searched (${formatBytes(file.size)}). Where '
          'there is the tool terminal, grep can do it.',
    NoLines.pdf => '$path is a PDF file. Open it with the tool `pdf`.',
    NoLines.document =>
      '$path is not plain text, so it was not searched. read_file shows the '
          'text of Office documents.',
    NoLines.notText => '$path is not a text file, so it was not searched.',
    NoLines.unreadable => '$path could not be read.',
  };

  /// Says which files were not searched: always when they may well have what was
  /// looked for, and others, such as pictures, when there is nothing else to say.
  static List<String> _leftOut(SearchResult result) {
    final large = <String>[];
    final documents = <String>[];
    final others = <String>[];
    for (final (:path, :reason, :size) in result.skipped) {
      switch (reason) {
        case NoLines.tooLarge:
          large.add('$path (${formatBytes(size)})');
        case NoLines.pdf || NoLines.document:
          documents.add(path);
        case NoLines.notText || NoLines.unreadable:
          others.add(path);
      }
    }
    final rest = result.total == 0
        ? [...documents, ...others]
        : const <String>[];
    return [
      if (large.isNotEmpty)
        'Not searched, because they are too large: ${_few(large)}.',
      if (rest.isNotEmpty)
        'Not searched, because they are not plain text: ${_few(rest)}.',
    ];
  }

  static String _few(List<String> names) => [
    names.take(5).join(', '),
    if (names.length > 5) 'and ${names.length - 5} more',
  ].join(' ');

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
      // With the name the model knows, which the lines of the result begin with.
      final file = File('${directory.path}/$path')
        ..createSync(recursive: true)
        ..writeAsBytesSync(bytes);
      return await _search(
        SearchRequest(
          root: directory.path,
          start: file.path,
          pattern: pattern,
          isNameSearch: false,
          context: _contextOf(arguments),
          offset: _offsetOf(arguments),
          limit: _limitOf(arguments),
        ),
        context,
        place: path,
        isFile: true,
      );
    } finally {
      directory.deleteSync(recursive: true);
    }
  }
}
