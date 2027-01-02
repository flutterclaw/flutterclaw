import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:path/path.dart' as p;

import '../../api/tool.dart';
import '../killable_work.dart';
import '../schema.dart';
import '../text_window.dart';
import '../tool_failure.dart';
import '../web/download.dart' show freePlaceIn;
import 'documents/document_problem.dart';
import 'making/made_file.dart';
import 'making/sheet_file.dart';
import 'making/word_file.dart';
import 'workspace_files.dart';

/// `make_document`: a new Word or Excel file.
final class MakeDocumentTool extends Tool {
  static const Duration _timeLimit = Duration(seconds: 40);

  @override
  final ToolDescriptor descriptor = ToolDescriptor(
    name: 'make_document',
    description:
        'Make a Word document (.docx) or an Excel spreadsheet (.xlsx), such as '
        'a letter, a report or a table of expenses. It cannot make PDF, '
        'PowerPoint or other kinds and cannot change an existing file: it '
        'always makes a new one. Hand it over with send_message, action '
        "'attach'.",
    parameters: schema(
      {
        'path': text(
          'The new file, relative to the workspace, with .docx or .xlsx.',
        ),
        'content': text(
          'For .docx: the whole text as Markdown with headings, **bold**, '
          '*italic*, lists, tables and links. A new line stays a new line.',
        ),
        'sheets': list(
          object(
            {
              'name': text('What the tab says.'),
              'columns': list(
                object({
                  'title': text('Goes into row 1, in bold.'),
                  'type': oneOf([
                    'text',
                    'number',
                    'date',
                  ], 'Left out, numbers and dates are recognized.'),
                  'width': {
                    'type': 'number',
                    'description': 'In characters. Left out, it fits.',
                  },
                }),
                'Titles and types. With titles, the first of the rows is row 2 '
                'of the sheet; without, it is the bold first row itself.',
              ),
              'rows': list(
                list({
                  'type': ['string', 'number', 'boolean', 'null'],
                }, null),
                'Lists of cells. Write numbers as 1234.5 without a currency '
                'and dates as 2026-03-09.',
              ),
              'formulas': list(
                object(
                  {
                    'cell': text('Such as B10.'),
                    'formula': text('In English, such as SUM(B2:B9).'),
                  },
                  required: ['cell', 'formula'],
                ),
                'The only place for formulas: in rows they are text.',
              ),
            },
            required: ['rows'],
          ),
          'For .xlsx: the sheets.',
        ),
      },
      required: ['path'],
    ),
    toolset: 'files',
    risk: ToolRisk.write,
    isParallelSafe: true,
    pathArguments: const ['path'],
  );

  @override
  ToolActionSummary describe(JsonMap arguments, Phrases say) {
    final content = _shown(arguments);
    return ToolActionSummary(
      action: [
        arguments.str('path') ?? '',
        if (content.isNotEmpty) '\n${middleCut(content, 4000, say: say)}',
      ].join('\n'),
      explanation: say('Makes a new document in the workspace.'),
      scope: 'files',
      scopeLabel: say('writing files in the workspace'),
      facts: ActionFacts(path: arguments.str('path'), content: content),
    );
  }

  /// What the file is going to hold, for a person.
  static String _shown(JsonMap arguments) => [
    ?arguments.text('content'),
    for (final sheet in arguments.objects('sheets')) ...[
      ?sheet.str('name'),
      if (sheet.objects('columns') case final columns when columns.isNotEmpty)
        columns.map((column) => column.str('title') ?? '').join(' | '),
      for (final row in sheet.list('rows'))
        row is List ? row.map((cell) => '${cell ?? ''}').join(' | ') : '$row',
      for (final formula in sheet.objects('formulas'))
        '${formula.str('cell')}: ${formula.str('formula')}',
      '',
    ],
  ].join('\n').trim();

  @override
  Future<ToolResult> run(JsonMap arguments, ToolContext context) async {
    final files = WorkspaceFiles(context);
    final sheets = arguments.list('sheets');
    final content = arguments.str('content') ?? '';
    final wanted = _pathOf(
      arguments.requireStr('path').trim(),
      isSheet: content.trim().isEmpty && sheets.isNotEmpty,
    );
    final isSheet = p.posix.extension(wanted).toLowerCase() == '.xlsx';
    if (isSheet && sheets.isEmpty) {
      throw const ToolFailure("An .xlsx file needs 'sheets' with 'rows'.");
    }
    if (!isSheet && content.trim().isEmpty) {
      throw const ToolFailure("A .docx file needs 'content', as Markdown.");
    }
    final resolved = files.resolveForWriting(wanted);
    final made = await _make((
      content: content,
      sheets: isSheet ? sheets : null,
    ), context.cancel);
    // Without a pause from here on, so that no other call takes the name.
    final shown = files.relative(resolved);
    final place = freePlaceIn(
      p.posix.dirname(shown),
      files,
      p.posix.basename(shown),
    );
    files.write(place, made.bytes);
    final name = files.relative(place);
    return ToolResult(
      text: [
        'Made $name (${formatBytes(made.bytes.length)}).',
        if (name != shown) '$shown was there already and is as it was.',
        ...made.notes,
      ].join(' '),
      summary: name,
      data: {'path': name, 'created': true},
    );
  }

  /// [path] with an ending, which says what it is going to be.
  static String _pathOf(String path, {required bool isSheet}) {
    final ending = p.posix.extension(path).toLowerCase();
    return switch (ending) {
      '.docx' || '.xlsx' => path,
      '' => '$path${isSheet ? '.xlsx' : '.docx'}',
      '.pdf' => throw const ToolFailure(
        'No PDF can be made here, only .docx and .xlsx. Offer the user a '
        '.docx, which Word and Google Docs can print or save as PDF.',
      ),
      _ => throw ToolFailure(
        'No $ending file can be made here, only .docx and .xlsx.',
      ),
    };
  }

  static Future<MadeFile> _make(_Job job, CancelToken cancel) async {
    final _Outcome outcome;
    try {
      // What a stranger wrote may be in it, shaped to keep a parser busy.
      outcome = await runKillable(
        _work,
        job,
        cancel: cancel,
        timeLimit: _timeLimit,
      );
    } on TimeoutException {
      throw const ToolFailure('Making it takes too long. Make it smaller.');
    } on IsolateWorkFailed {
      throw const ToolFailure('It could not be made. Use simpler content.');
    }
    return outcome.file ?? (throw ToolFailure(outcome.problem!));
  }
}

/// The text of a Word file, or the sheets of an Excel file.
typedef _Job = ({String content, List<Object?>? sheets});
typedef _Outcome = ({MadeFile? file, String? problem});

_Outcome _work(_Job job) {
  try {
    final sheets = job.sheets;
    return (
      file: sheets == null ? makeWordFile(job.content) : makeSheetFile(sheets),
      problem: null,
    );
  } on DocumentProblem catch (problem) {
    return (file: null, problem: problem.message);
  }
}
