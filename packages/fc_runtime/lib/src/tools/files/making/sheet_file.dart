import 'dart:math';

import 'made_file.dart';
import 'sheet_plan.dart';

const String _space =
    'http://schemas.openxmlformats.org/spreadsheetml/2006/main';

/// An Excel file with the argument `sheets`.
MadeFile makeSheetFile(List<Object?> given) {
  final plans = SheetPlan.readAll(given);
  final strings = _Strings();
  final notes = _Notes();
  final sheets = [
    for (final (index, plan) in plans.indexed)
      _Sheet(plan, strings, notes).write(isFirst: index == 0),
  ];
  const folder = 'xl';
  String partOf(int index) => 'worksheets/sheet${index + 1}.xml';
  PartLink part(String id, String type, String target) =>
      (id: id, type: type, target: target, isOutside: false);
  return MadeFile(
    officePackage(
      main: '$folder/workbook.xml',
      types: {
        '$folder/workbook.xml': 'spreadsheetml.sheet.main',
        '$folder/styles.xml': 'spreadsheetml.styles',
        '$folder/sharedStrings.xml': 'spreadsheetml.sharedStrings',
        for (var index = 0; index < sheets.length; index++)
          '$folder/${partOf(index)}': 'spreadsheetml.worksheet',
      },
      parts: {
        '$folder/workbook.xml': [
          '$xmlHead<workbook xmlns="$_space" xmlns:r="$officeRelations">',
          '<bookViews><workbookView/></bookViews><sheets>',
          for (final (index, plan) in plans.indexed)
            '<sheet name="${xmlText(plan.name)}" sheetId="${index + 1}" '
                'r:id="sheet${index + 1}"/>',
          // Nothing here has calculated anything, so whoever opens it does.
          '</sheets><calcPr fullCalcOnLoad="1"/></workbook>',
        ].join(),
        '$folder/_rels/workbook.xml.rels': relationsXml([
          for (var index = 0; index < sheets.length; index++)
            part('sheet${index + 1}', 'worksheet', partOf(index)),
          part('styles', 'styles', 'styles.xml'),
          part('strings', 'sharedStrings', 'sharedStrings.xml'),
        ]),
        '$folder/styles.xml': _styles,
        '$folder/sharedStrings.xml': strings.write(),
        for (final (index, sheet) in sheets.indexed)
          '$folder/${partOf(index)}': sheet,
      },
    ),
    notes.write(),
  );
}

/// The looks of cells, in the order of [_styles].
enum _Look { plain, title, date, dateTime, wrapped, literal, wrappedLiteral }

/// The two formats for dates are those that every program shows the way its
/// user writes dates.
final String _styles = [
  '$xmlHead<styleSheet xmlns="$_space"><fonts count="2">',
  '<font><sz val="11"/><name val="Calibri"/></font>',
  '<font><b/><sz val="11"/><name val="Calibri"/></font></fonts>',
  '<fills count="2"><fill><patternFill patternType="none"/></fill>',
  '<fill><patternFill patternType="gray125"/></fill></fills>',
  '<borders count="1"><border><left/><right/><top/><bottom/><diagonal/>',
  '</border></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" ',
  'fillId="0" borderId="0"/></cellStyleXfs>',
  '<cellXfs count="${_Look.values.length}">',
  for (final look in _Look.values)
    switch (look) {
      _Look.title => _format(font: 1, isWrapped: true),
      _Look.date => _format(number: 14),
      _Look.dateTime => _format(number: 22),
      _Look.plain || _Look.literal => _format(isLiteral: look == _Look.literal),
      _Look.wrapped || _Look.wrappedLiteral => _format(
        isWrapped: true,
        isLiteral: look == _Look.wrappedLiteral,
      ),
    },
  '</cellXfs><cellStyles count="1"><cellStyle name="Normal" xfId="0" ',
  'builtinId="0"/></cellStyles></styleSheet>',
].join();

String _format({
  int number = 0,
  int font = 0,
  bool isWrapped = false,
  bool isLiteral = false,
}) =>
    '<xf numFmtId="$number" fontId="$font" fillId="0" borderId="0" xfId="0"'
    '${number == 0 ? '' : ' applyNumberFormat="1"'}'
    '${font == 0 ? '' : ' applyFont="1"'}${isLiteral ? ' quotePrefix="1"' : ''}'
    '${isWrapped ? ' applyAlignment="1"><alignment vertical="top" wrapText="1"/></xf>' : '/>'}';

/// The texts of all sheets, each of them once.
final class _Strings {
  final Map<String, int> _places = {};

  int placeOf(String text) => _places.putIfAbsent(text, () => _places.length);

  String write() => [
    '$xmlHead<sst xmlns="$_space" uniqueCount="${_places.length}">',
    for (final text in _places.keys)
      '<si><t xml:space="preserve">${xmlText(text)}</t></si>',
    '</sst>',
  ].join();
}

/// Cells that are not what the model may think they are.
final class _Notes {
  final List<String> _looksLikeFormula = [];
  final List<String> _staysText = [];
  var hasFormulas = false;

  void looksLikeFormula(String cell) => _looksLikeFormula.add(cell);
  void staysText(String cell) => _staysText.add(cell);

  List<String> write() => [
    if (_looksLikeFormula.isNotEmpty)
      "These begin with = and are text. A formula goes to 'formulas': "
          '${_some(_looksLikeFormula)}.',
    if (_staysText.isNotEmpty)
      'These are not a number or a date as their column says, so they are '
          'text and nothing is calculated with them: ${_some(_staysText)}.',
    if (hasFormulas)
      'The results of the formulas appear when it is opened in Excel, Google '
          'Sheets, Numbers or LibreOffice. A mere preview may leave them empty.',
  ];

  static String _some(List<String> cells) =>
      '${cells.take(10).join(', ')}'
      '${cells.length > 10 ? ' and ${cells.length - 10} more' : ''}';
}

final class _Sheet {
  _Sheet(this._plan, this._strings, this._notes);

  static const double _narrowest = 9;
  static const double _widest = 60;

  /// Programs take these at the beginning of a text for a formula as soon as
  /// somebody edits the cell.
  static const Set<String> _signs = {'=', '+', '-', '@'};

  final SheetPlan _plan;
  final _Strings _strings;
  final _Notes _notes;

  String write({required bool isFirst}) {
    final rows = _plan.rows;
    final last = _plan.formulas.keys.fold(
      rows.length,
      (most, place) => max(most, place.$1 + 1),
    );
    final widths = _widths();
    final inRow = <int, Map<int, String>>{};
    _plan.formulas.forEach((place, formula) {
      (inRow[place.$1] ??= {})[place.$2] = formula;
    });
    _notes.hasFormulas |= inRow.isNotEmpty;
    final titles = rows.firstOrNull?.whereType<String>().join(' ') ?? '';
    final out = StringBuffer('$xmlHead<worksheet xmlns="$_space"><sheetViews>')
      ..write('<sheetView workbookViewId="0"')
      ..write(startsFromRight(titles) ? ' rightToLeft="1"' : '')
      ..write(isFirst ? ' tabSelected="1">' : '>');
    if (last > 1 && rows.isNotEmpty) {
      out.write(
        '<pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" '
        'state="frozen"/>',
      );
    }
    out.write('</sheetView></sheetViews>');
    if (widths.isNotEmpty) {
      out.write('<cols>');
      for (final (index, width) in widths.indexed) {
        out.write(
          '<col min="${index + 1}" max="${index + 1}" width="$width" '
          'customWidth="1"/>',
        );
      }
      out.write('</cols>');
    }
    out.write('<sheetData>');
    final numbers = {
      for (var row = 0; row < rows.length; row++) row,
      ...inRow.keys,
    }.toList()..sort();
    for (final row in numbers) {
      final cells = row < rows.length ? rows[row] : const <Object?>[];
      final formulas = inRow[row] ?? const {};
      final end = formulas.keys.fold(
        cells.length,
        (most, column) => max(most, column + 1),
      );
      out.write('<row r="${row + 1}">');
      for (var column = 0; column < end; column++) {
        final formula = formulas[column];
        out.write(
          formula == null
              ? _cell(
                  row,
                  column,
                  column < cells.length ? cells[column] : null,
                  widths[column],
                )
              : _formula(row, column, formula),
        );
      }
      out.write('</row>');
    }
    out.write('</sheetData></worksheet>');
    return '$out';
  }

  ColumnType _typeOf(int column) => column < _plan.columns.length
      ? _plan.columns[column].type
      : ColumnType.any;

  List<double> _widths() {
    final count = [
      _plan.columns.length,
      for (final row in _plan.rows) row.length,
      for (final (_, column) in _plan.formulas.keys) column + 1,
    ].reduce(max);
    final longest = List<double>.filled(count, _narrowest);
    for (final row in _plan.rows) {
      for (final (column, cell) in row.indexed) {
        longest[column] = max(longest[column], '${cell ?? ''}'.length + 2);
      }
    }
    return [
      for (final (column, width) in longest.indexed)
        switch (column < _plan.columns.length
            ? _plan.columns[column].width
            : null) {
          final wanted? when wanted > 0 => wanted.clamp(1, 255).toDouble(),
          _ => min(width, _widest),
        },
    ];
  }

  String _formula(int row, int column, String formula) {
    final look = row == 0
        ? _Look.title
        : _typeOf(column) == ColumnType.date
        ? _Look.date
        : _Look.plain;
    return '<c r="${_nameOf(row, column)}" s="${look.index}">'
        '<f>${xmlText(formula)}</f></c>';
  }

  String _cell(int row, int column, Object? value, double width) {
    final name = _nameOf(row, column);
    String cell(_Look look, String type, Object value) =>
        '<c r="$name" s="${look.index}"$type><v>$value</v></c>';
    final type = row == 0 ? ColumnType.any : _typeOf(column);
    final look = row == 0 ? _Look.title : _Look.plain;
    if (value is bool) return cell(look, ' t="b"', value ? 1 : 0);
    final text = '${value ?? ''}';
    if (text.isEmpty) return '';
    if (type != ColumnType.text) {
      final number = value is num
          ? value
          : type == ColumnType.number
          ? double.tryParse(text.trim())
          : null;
      if (number != null && _isKept(number, text)) {
        return cell(look, '', number);
      }
      if (type != ColumnType.number && row > 0) {
        if (_dayOf(text.trim()) case (final day, final hasTime)?) {
          return cell(hasTime ? _Look.dateTime : _Look.date, '', day);
        }
      }
      if (type != ColumnType.any) _notes.staysText(name);
    }
    final isLiteral = _signs.contains(text[0]);
    if (text[0] == '=') _notes.looksLikeFormula(name);
    final isWrapped = text.contains('\n') || text.length > width;
    return cell(
      row == 0
          ? _Look.title
          : isLiteral
          ? (isWrapped ? _Look.wrappedLiteral : _Look.literal)
          : (isWrapped ? _Look.wrapped : _Look.plain),
      ' t="s"',
      _strings.placeOf(text),
    );
  }

  /// Whether a cell can hold [number], written as [text]. Excel keeps 15 digits
  /// and makes zeros of the others, as in the number of a card. Of a broken
  /// number that only rounds the last places.
  static bool _isKept(num number, String text) =>
      number.isFinite &&
      (number % 1 != 0 ||
          text
                  .replaceAll(RegExp(r'\.0*$|e.*|\D', caseSensitive: false), '')
                  .length <=
              15);

  static final RegExp _date = RegExp(
    r'^(\d{4})-(\d\d)-(\d\d)(?:[T ](\d\d):(\d\d)(?::(\d\d))?)?$',
  );

  /// A date the way a sheet counts it: in days. Null when [text] is none that
  /// Excel knows.
  static (num, bool)? _dayOf(String text) {
    final match = _date.firstMatch(text);
    if (match == null) return null;
    final [year, month, day, hour, minute, second] = [
      for (var group = 1; group <= 6; group++) int.parse(match[group] ?? '0'),
    ];
    final at = DateTime.utc(year, month, day, hour, minute, second);
    // A day such as February 30 would become another one.
    if (at.month != month ||
        at.day != day ||
        at.hour != hour ||
        at.minute != minute ||
        // Excel believes that 1900 was a leap year, so days before March of
        // it are off by one.
        at.isBefore(DateTime.utc(1900, 3))) {
      return null;
    }
    final seconds = at.difference(DateTime.utc(1899, 12, 30)).inSeconds;
    return seconds % Duration.secondsPerDay == 0
        ? (seconds ~/ Duration.secondsPerDay, match[4] != null)
        : (seconds / Duration.secondsPerDay, true);
  }

  static String _nameOf(int row, int column) {
    var letters = '';
    for (var left = column + 1; left > 0; left = (left - 1) ~/ 26) {
      letters = '${String.fromCharCode(0x41 + (left - 1) % 26)}$letters';
    }
    return '$letters${row + 1}';
  }
}
