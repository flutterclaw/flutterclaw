import 'dart:async';
import 'dart:io';

import 'package:fc_core/fc_core.dart';

import '../../api/tool.dart';
import '../../attachments/attachment_place.dart';
import '../files/text_decoding.dart';
import '../files/workspace_files.dart';
import '../killable_work.dart';
import '../schema.dart';
import '../tool_failure.dart';
import '../tool_traits.dart';
import 'column_totals.dart';
import 'expression.dart';

/// `calculate`: an expression, or the totals of a column in a CSV file. Models
/// get long sums wrong and say so with confidence.
final class CalculateTool extends Tool implements HasVariableTrust {
  CalculateTool();

  static const Duration _maxTime = Duration(seconds: 30);

  @override
  final ToolDescriptor descriptor = ToolDescriptor(
    name: 'calculate',
    description:
        'Calculate exactly: an expression, or the sum, average, count, min or '
        'max of a column in a CSV file. Use this instead of adding up in your '
        'head. Give either expression or path. Different currencies are kept '
        'apart, and rows that cannot be read are named.',
    parameters: schema({
      'expression': text(
        'Such as round((3 * 12.40 + 5) / 2, 2). Numbers with a dot, '
        '+ - * / ( ), % after a number for a hundredth of it, round(x, places).',
      ),
      'path': text('CSV file, relative to the workspace.'),
      'value': text(
        'Column with the numbers. For count, only rows with something in it '
        'count; without it all do.',
      ),
      'operation': oneOf(
        [for (final operation in ColumnOperation.values) operation.name],
        'What to calculate of the column.',
        fallback: 'sum',
      ),
      'group_by': text('Column for one result each, such as category.'),
      'group_length': integer(
        'Group by this many first characters, such as 7 for the months of '
        'dates like 2026-03-09.',
        min: 1,
      ),
      'where': object(
        {},
        description:
            'Only rows where each of these columns has this value or begins '
            'with it, such as {"category": "food", "date": "2026-03"}.',
      ),
      'decimal': oneOf([
        '.',
        ',',
      ], 'Decimal mark in the file. Leave it out to see it from the column.'),
    }),
    toolset: 'files',
    isParallelSafe: true,
    pathArguments: const ['path'],
  );

  /// Names of groups and cells that are no number are quoted from the file.
  @override
  bool returnsUntrustedText(JsonMap arguments, ToolResult result) =>
      isInAttachments(arguments.str('path') ?? '');

  @override
  ToolActionSummary describe(JsonMap arguments, Phrases say) =>
      ToolActionSummary(
        action: arguments.text('path') ?? arguments.str('expression') ?? '',
        explanation: say('Calculates, and changes nothing.'),
      );

  @override
  Future<ToolResult> run(JsonMap arguments, ToolContext context) async {
    final expression = arguments.text('expression');
    final path = arguments.text('path');
    if ((expression == null) == (path == null)) {
      throw const ToolFailure(
        'Give either an expression, or the path of a CSV file.',
      );
    }
    if (expression != null) {
      final (:text, :isRounded) = valueOfExpression(expression).written();
      return ToolResult(
        text: [
          text,
          if (isRounded) '[Rounded to 10 places.]',
          if (expression.contains('%'))
            '[% means divided by 100: 100 + 15% is 100.15. To add 15 percent, '
                'multiply by 1.15.]',
        ].join('\n'),
        summary: context.say('Calculated'),
      );
    }
    return _column(path!, arguments, context);
  }

  static Future<ToolResult> _column(
    String path,
    JsonMap arguments,
    ToolContext context,
  ) async {
    final operation =
        ColumnOperation.values.asNameMap()[arguments.str('operation')] ??
        ColumnOperation.sum;
    final value = arguments.text('value');
    if (value == null && operation != ColumnOperation.count) {
      throw const ToolFailure('Give value: the column with the numbers.');
    }
    final files = WorkspaceFiles(context);
    final resolved = files.resolve(path);
    final shown = files.relative(resolved);
    final type = files.typeOf(resolved);
    if (type == FileSystemEntityType.notFound) {
      throw ToolFailure('$shown does not exist.');
    }
    if (type == FileSystemEntityType.directory) {
      throw ToolFailure('$shown is a directory. Give a CSV file.');
    }
    final decoded = decodeText(files.read(resolved));
    if (decoded == null) {
      throw ToolFailure(
        '$shown is not a text file. Only CSV files can be calculated. Of a '
        'sheet, read the numbers with read_file and write them to a CSV file.',
      );
    }
    final answer = await _answer((
      text: decoded.text,
      operation: operation,
      value: value,
      groupBy: arguments.text('group_by'),
      groupLength: switch (arguments.integer('group_length')) {
        final length? when length > 0 => length,
        _ => null,
      },
      where: _conditionsOf(arguments),
      hasComma: switch (arguments.str('decimal')) {
        ',' => true,
        '.' => false,
        _ => null,
      },
    ), context);
    if (answer.problem case final problem?) {
      throw ToolFailure(
        '$shown: $problem',
        quotesOthers: isInAttachments(path),
      );
    }
    return ToolResult(
      text: '$shown\n${answer.text}',
      summary: context.say('Calculated from {path}', {'path': shown}),
      data: {'path': shown},
    );
  }

  /// In an isolate of its own: a file of some megabytes takes seconds.
  static Future<ColumnAnswer> _answer(
    ColumnQuestion question,
    ToolContext context,
  ) async {
    try {
      return await runKillable(
        answerAbout,
        question,
        cancel: context.cancel,
        timeLimit: _maxTime,
      );
    } on TimeoutException {
      throw const ToolFailure(
        'The file takes too long to calculate. Split it into smaller ones.',
      );
    } on IsolateWorkFailed {
      throw const ToolFailure('The file could not be calculated.');
    }
  }

  static Map<String, String> _conditionsOf(JsonMap arguments) {
    final conditions = <String, String>{};
    for (final MapEntry(key: column, :value)
        in (arguments.object('where') ?? const {}).entries) {
      if (value is List || value is Map) {
        throw const ToolFailure('In where, every column takes one value.');
      }
      if (value != null) conditions[column] = '$value';
    }
    return conditions;
  }
}
