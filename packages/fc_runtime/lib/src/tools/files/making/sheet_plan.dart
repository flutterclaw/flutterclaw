import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import '../documents/document_problem.dart';
import 'sheet_formula.dart';

/// What the cells of a column are.
enum ColumnType { any, text, number, date }

/// A column of a sheet, with its title in the first row.
typedef ColumnPlan = ({String title, ColumnType type, double? width});

/// A sheet as the model described it, checked.
@immutable
final class SheetPlan {
  const SheetPlan._(this.name, this.columns, this.rows, this.formulas);

  static const int maxColumns = 1000;
  static const int _maxCells = 500000;

  /// What one cell holds in Excel.
  static const int _maxText = 32767;

  final String name;
  final List<ColumnPlan> columns;

  /// The rows as they stand there, the titles among them.
  final List<List<Object?>> rows;

  /// Formulas by row and column, both from 0.
  final Map<(int, int), String> formulas;

  /// Reads the argument `sheets`. Throws a [DocumentProblem].
  static List<SheetPlan> readAll(List<Object?> given) {
    final sheets = [for (final sheet in given) ?asJsonMap(sheet)];
    if (sheets.isEmpty || sheets.length != given.length) {
      throw const DocumentProblem(
        "An .xlsx file needs 'sheets', a list of objects with 'rows'.",
      );
    }
    final names = <String>[];
    for (final (index, sheet) in sheets.indexed) {
      final name = sheet.str('name')?.trim() ?? '';
      names.add(_checkedName(name.isEmpty ? 'Sheet${index + 1}' : name, names));
    }
    var cells = 0;
    return [
      for (final (index, sheet) in sheets.indexed)
        _read(sheet, names[index], {...names}, (count) {
          cells += count;
          if (cells > _maxCells) {
            throw const DocumentProblem('These are too many cells.');
          }
        }),
    ];
  }

  /// Excel calls a file with another name damaged.
  static String _checkedName(String name, List<String> others) {
    final problem =
        name.length > 31 ||
            name.contains(RegExp(r"[\[\]:*?/\\\x00-\x1f]|^'|'$"))
        ? 'cannot be one: it has at most 31 characters and none of '
              r"[ ] : * ? / \ and no ' at an end"
        : name.toLowerCase() == 'history' ||
              others.any((other) => other.toLowerCase() == name.toLowerCase())
        ? 'is taken'
        : null;
    if (problem == null) return name;
    throw DocumentProblem('The name "$name" of a sheet $problem.');
  }

  static SheetPlan _read(
    JsonMap sheet,
    String name,
    Set<String> names,
    void Function(int cells) count,
  ) {
    final columns = [
      for (final column in sheet.objects('columns'))
        (
          title: column.str('title')?.trim() ?? '',
          type:
              ColumnType.values.asNameMap()[column.str('type')] ??
              ColumnType.any,
          width: column.number('width'),
        ),
    ];
    final rows = <List<Object?>>[
      if (columns.any((column) => column.title.isNotEmpty))
        [for (final column in columns) column.title],
    ];
    for (final row in sheet.list('rows')) {
      if (row is! List<Object?>) {
        throw DocumentProblem(
          'Every row of the sheet $name is a list of cells: ["Bread", 2.5].',
        );
      }
      rows.add(row);
      count(row.length);
      if (row.length > maxColumns) {
        throw const DocumentProblem('A row has more than $maxColumns cells.');
      }
      for (final cell in row) {
        if (cell is List || cell is Map) {
          throw DocumentProblem(
            'A cell in row ${rows.length} of the sheet $name is a list or an '
            'object. A cell is text, a number, true or false. Formulas go to '
            "'formulas'.",
          );
        }
        if (cell is String && cell.length > _maxText) {
          throw const DocumentProblem(
            'A cell holds at most $_maxText characters.',
          );
        }
      }
    }
    final formulas = <(int, int), String>{};
    for (final given in sheet.objects('formulas')) {
      formulas[_placeOf(given.str('cell') ?? '')] = checkedFormula(
        given.str('formula') ?? '',
        names,
      );
    }
    if (rows.isEmpty && formulas.isEmpty) {
      throw DocumentProblem('The sheet $name has no rows.');
    }
    return SheetPlan._(name, columns, rows, formulas);
  }

  static (int, int) _placeOf(String cell) {
    final match = RegExp(r'^([A-Z]{1,2})([1-9]\d{0,5})$')
        .firstMatch(cell.trim().toUpperCase());
    final column =
        match?[1]!.codeUnits.fold(0, (sum, unit) => sum * 26 + unit - 0x40) ??
        0;
    if (match == null || column > maxColumns) {
      throw DocumentProblem(
        "'$cell' is no cell for a formula. Name one, such as B10.",
      );
    }
    return (int.parse(match[2]!) - 1, column - 1);
  }
}
