import '../text_window.dart';
import 'amounts.dart';
import 'csv_table.dart';
import 'exact_number.dart';

enum ColumnOperation { sum, average, count, min, max }

/// What is asked about a CSV file. Names of columns are written as the model
/// gave them.
typedef ColumnQuestion = ({
  String text,
  ColumnOperation operation,
  String? value,
  String? groupBy,

  /// How many characters of a group count, or null for all.
  int? groupLength,

  /// What the cells of a column have to be or begin with.
  Map<String, String> where,

  /// Whether the decimal mark is a comma; null to see it from the column.
  bool? hasComma,
});

/// Words for the model, or what is wrong. A [problem] can name columns of the
/// file.
typedef ColumnAnswer = ({String text, String? problem});

/// Answers [question]. Every row that is not counted is named, because a total
/// with rows missing looks like any other.
ColumnAnswer answerAbout(ColumnQuestion question) {
  final needed = [?question.value, ?question.groupBy, ...question.where.keys];
  final head = findHead(question.text, needed);
  if (head == null) return (text: '', problem: 'The file is empty.');
  final columns = [for (final name in head.columns) plainName(name)];
  for (final name in needed) {
    if (columns.contains(plainName(name))) continue;
    final there = [for (final name in head.columns) _short(name)].join(', ');
    return (
      text: '',
      problem:
          'The file has no column "${_short(name)}". Its columns are: '
          '${oneLine(there, 1000)}.',
    );
  }
  final read = readCsv(question.text, delimiter: head.delimiter);
  if (read.openLine case final line?) {
    return (
      text: '',
      problem:
          'The quotation mark that opens in line $line is never closed, so the '
          'rows after it cannot be told apart. Correct that line first.',
    );
  }
  return (
    text: _Totals(
      question,
      head,
      columns,
    ).of(read.rows.skip(head.index + 1).toList()),
    problem: null,
  );
}

/// The numbers of one currency, or of one group in it.
final class _Tally {
  _Tally(this.label, this.unit);

  final String label;
  final String unit;
  int rows = 0;
  int places = 0;
  ExactNumber sum = ExactNumber.zero;
  ExactNumber? _smallest;
  ExactNumber? _largest;
  int _lineOfSmallest = 0;
  int _lineOfLargest = 0;

  void add(Amount amount, int line) {
    rows++;
    sum += amount.value;
    if (amount.places > places) places = amount.places;
    if (_smallest == null || amount.value.compareTo(_smallest!) < 0) {
      _smallest = amount.value;
      _lineOfSmallest = line;
    }
    if (_largest == null || amount.value.compareTo(_largest!) > 0) {
      _largest = amount.value;
      _lineOfLargest = line;
    }
  }

  ExactNumber result(ColumnOperation operation) => switch (operation) {
    ColumnOperation.sum => sum,
    ColumnOperation.average => sum / ExactNumber.whole(rows),
    ColumnOperation.min => _smallest!,
    ColumnOperation.max => _largest!,
    ColumnOperation.count => ExactNumber.whole(rows),
  };

  /// `214.80 EUR (12 rows)`, or only the rows when they are what is counted.
  String write(ColumnOperation operation) {
    final counted = rows == 1 ? '1 row' : '$rows rows';
    if (operation == ColumnOperation.count) return counted;
    final (:text, :isRounded) = result(operation).written(places: places);
    return [
      text,
      if (unit.isNotEmpty) ' ${_short(unit)}',
      ' ($counted',
      if (operation == ColumnOperation.min) ', line $_lineOfSmallest',
      if (operation == ColumnOperation.max) ', line $_lineOfLargest',
      if (isRounded) ', rounded to ${ExactNumber.roundedPlaces} places',
      ')',
    ].join();
  }
}

final class _Totals {
  _Totals(this._question, this._head, List<String> columns)
    : _value = _indexOf(columns, _question.value),
      _group = _indexOf(columns, _question.groupBy),
      _currency = _indexOf(columns, 'currency'),
      _where = {
        for (final MapEntry(:key, :value) in _question.where.entries)
          _indexOf(columns, key)!: value.trim().toLowerCase(),
      };

  static const int _maxGroups = 100;
  static const int _maxNamed = 10;

  final ColumnQuestion _question;
  final CsvHead _head;
  final int? _value;
  final int? _group;
  final int? _currency;
  final Map<int, String> _where;

  final Map<String, _Tally> _all = {};
  final Map<(String, String), _Tally> _groups = {};
  final List<String> _misfits = [];
  final List<String> _unreadable = [];
  int _empty = 0;

  static int? _indexOf(List<String> columns, String? name) =>
      switch (name == null ? -1 : columns.indexOf(plainName(name))) {
        -1 => null,
        final index => index,
      };

  String of(List<CsvRow> all) {
    final rows = <CsvRow>[];
    for (final row in all) {
      if (_fits(row)) {
        rows.add(row);
      } else {
        _misfits.add(
          row.line == row.lastLine
              ? 'line ${row.line}'
              : 'lines ${row.line} to ${row.lastLine}',
        );
      }
    }
    final exact = {
      for (final MapEntry(key: column, value: wanted) in _where.entries)
        column:
            wanted.isEmpty ||
            rows.any((row) => _cell(row, column).toLowerCase() == wanted),
    };
    final style = _styleOf(rows);
    for (final row in rows) {
      if (_isWanted(row, exact)) _count(row, hasComma: style.hasComma);
    }
    return _write(rows.length + _misfits.length, exact, style);
  }

  /// A row with more columns than there are names usually has a comma that
  /// should stand in quotation marks, which moves the amount to the next one.
  bool _fits(CsvRow row) =>
      !row.isBroken &&
      row.fields.skip(_head.columns.length).every((cell) => cell.trim() == '');

  static String _cell(CsvRow row, int column) =>
      column < row.fields.length ? row.fields[column].trim() : '';

  bool _isWanted(CsvRow row, Map<int, bool> exact) =>
      _where.entries.every((condition) {
        final cell = _cell(row, condition.key).toLowerCase();
        return exact[condition.key]!
            ? cell == condition.value
            : cell.startsWith(condition.value);
      });

  NumberStyle _styleOf(List<CsvRow> rows) {
    final value = _value;
    if (_question.hasComma case final given?) {
      return (hasComma: given, unsure: null);
    }
    if (value == null || _question.operation == ColumnOperation.count) {
      return (hasComma: false, unsure: null);
    }
    return styleOf(
      [for (final row in rows) _cell(row, value)],
      // Programs separate columns with a semicolon where the comma is taken.
      otherwise: _head.delimiter == ';',
    );
  }

  void _count(CsvRow row, {required bool hasComma}) {
    final value = _value;
    final cell = value == null ? '' : _cell(row, value);
    if (value != null && cell.isEmpty) {
      _empty++;
      return;
    }
    if (_question.operation == ColumnOperation.count) {
      final one = (value: ExactNumber.zero, places: 0, unit: '');
      _add(row, one, unit: '');
      return;
    }
    final amount = amountIn(cell, hasComma: hasComma);
    if (amount == null) {
      _unreadable.add('line ${row.line} ("${_short(cell)}")');
      return;
    }
    final currency = switch (_currency) {
      final column? when column != value => _cell(row, column),
      _ => '',
    };
    final isSame = currency.toLowerCase() == amount.unit.toLowerCase();
    _add(
      row,
      amount,
      unit: isSame ? currency : '$currency ${amount.unit}'.trim(),
    );
  }

  void _add(CsvRow row, Amount amount, {required String unit}) {
    final unitKey = unit.toLowerCase();
    (_all[unitKey] ??= _Tally('', unit)).add(amount, row.line);
    final column = _group;
    if (column == null) return;
    final cell = _cell(row, column);
    final length = _question.groupLength;
    final label = length == null ? cell : safeHead(cell, length).trim();
    (_groups[(unitKey, label.toLowerCase())] ??= _Tally(
      label,
      unit,
    )).add(amount, row.line);
  }

  String _write(int count, Map<int, bool> exact, NumberStyle style) {
    final operation = _question.operation;
    final units = _all.values.toList()..sort((a, b) => b.rows - a.rows);
    final name = [
      '${operation.name[0].toUpperCase()}${operation.name.substring(1)}',
      if (_value case final column?) ' of "${_short(_head.columns[column])}"',
    ].join();
    return [
      if (units.isEmpty)
        'There is nothing to calculate: none of the $count rows counts.'
      else
        for (final unit in units) '$name: ${unit.write(operation)}',
      if (units.length > 1)
        'Different currencies or units are kept apart. Never add them.',
      if (units.isNotEmpty && _group != null) ..._writeGroups(units),
      if (exact.isNotEmpty) _conditions(exact),
      if (_empty > 0)
        'Rows with nothing in "${_short(_head.columns[_value!])}", not '
            'counted: $_empty.',
      if (_unreadable.isNotEmpty)
        'NOT COUNTED, because "${_short(_head.columns[_value!])}" is not a '
            'number there: ${_some(_unreadable)}. Tell the user.',
      if (_misfits.isNotEmpty)
        'NOT COUNTED, because the row does not fit the columns; a text with a '
            'separator in it needs quotation marks: ${_some(_misfits)}. Tell '
            'the user.',
      ?_styleNote(style),
    ].join('\n');
  }

  List<String> _writeGroups(List<_Tally> units) {
    final operation = _question.operation;
    final order = {
      for (final (index, unit) in units.indexed) unit.unit.toLowerCase(): index,
    };
    final groups = _groups.values.toList()
      ..sort((a, b) {
        final byUnit =
            order[a.unit.toLowerCase()]! - order[b.unit.toLowerCase()]!;
        if (byUnit != 0) return byUnit;
        return b.result(operation).size.compareTo(a.result(operation).size);
      });
    return [
      'By "${_short(_head.columns[_group!])}":',
      for (final group in groups.take(_maxGroups))
        '- ${group.label.isEmpty ? '(empty)' : _short(group.label)}: '
            '${group.write(operation)}',
      if (groups.length > _maxGroups)
        '… and ${groups.length - _maxGroups} more groups, smaller than these. '
            'All of them are in the result above.',
    ];
  }

  /// Without the text that was asked for, which the model knows.
  String _conditions(Map<int, bool> exact) => [
    'Only rows where ',
    [
      for (final MapEntry(key: column, value: isExact) in exact.entries)
        '"${_short(_head.columns[column])}" '
            '${isExact ? 'is exactly' : 'begins with'} what you gave',
    ].join(' and '),
    '.',
  ].join();

  static String? _styleNote(NumberStyle style) => switch (style) {
    (:final hasComma, unsure: final cell?) =>
      'No number in the column shows which mark is the decimal one. It was '
          'taken to be the ${hasComma ? 'comma' : 'dot'}, so "${_short(cell)}" '
          'is ${amountIn(cell, hasComma: hasComma)!.value.written().text}. Say '
          'so, or call again with the other decimal.',
    (hasComma: true, unsure: null) =>
      'The comma was read as the decimal mark of this column.',
    _ => null,
  };

  static String _some(List<String> names) => [
    names.take(_maxNamed).join(', '),
    if (names.length > _maxNamed) ' and ${names.length - _maxNamed} more',
  ].join();
}

/// A piece of the file, as one short line.
String _short(String cell) => oneLine(cell, 60);
