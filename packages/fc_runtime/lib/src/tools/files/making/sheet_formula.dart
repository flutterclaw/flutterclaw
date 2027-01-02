import '../documents/document_problem.dart';

/// The functions a formula may use, by how many values they take. Every one of
/// them only calculates: none opens an address, a file or a program, which a
/// formula that comes from a stranger would otherwise do on the computer of
/// whoever opens the sheet.
const Map<(int, int), String> _functions = {
  (0, 0): 'TODAY NOW PI TRUE FALSE RAND',
  (0, 1): 'ROW COLUMN',
  (1, 1):
      'ABS SQRT EXP LN INT EVEN ODD SIGN FACT RADIANS DEGREES SIN COS TAN '
      'ASIN ACOS ATAN YEAR MONTH DAY HOUR MINUTE SECOND LEN LOWER UPPER '
      'PROPER TRIM CLEAN CHAR CODE VALUE DATEVALUE TIMEVALUE ISBLANK ISNUMBER '
      'ISTEXT ISERROR ISNA ISLOGICAL NOT COUNTBLANK ROWS COLUMNS T N',
  (1, 2): 'LOG LEFT RIGHT WEEKDAY WEEKNUM TRUNC',
  (1, 3): 'CEILING FLOOR',
  (1, 255):
      'SUM AVERAGE MIN MAX COUNT COUNTA MEDIAN PRODUCT STDEV VAR MODE AND OR '
      'CONCATENATE SUMPRODUCT GCD LCM SUMSQ GEOMEAN',
  (2, 2):
      'ROUND ROUNDUP ROUNDDOWN MOD POWER QUOTIENT COUNTIF EDATE EOMONTH '
      'IFERROR IFNA LARGE SMALL PERCENTILE QUARTILE TEXT REPT EXACT '
      'RANDBETWEEN MROUND DAYS',
  (2, 3):
      'IF SUMIF AVERAGEIF RANK FIND SEARCH NETWORKDAYS WORKDAY MATCH YEARFRAC',
  (2, 4): 'INDEX',
  (2, 255): 'CHOOSE SUBTOTAL',
  (3, 3): 'DATE TIME MID DATEDIF',
  (3, 4): 'VLOOKUP HLOOKUP SUBSTITUTE',
  (3, 5): 'PMT PV FV NPER OFFSET',
  (4, 4): 'REPLACE',
  (2, 254): 'COUNTIFS NPV IFS',
  (3, 255): 'SUMIFS AVERAGEIFS MINIFS MAXIFS TEXTJOIN',
  (3, 6): 'RATE',
  (1, 254): 'CONCAT',
};

/// These came after the format, and Excel only knows them by a longer name.
const Set<String> _later = {
  'DAYS', 'IFNA', 'IFS', 'MINIFS', 'MAXIFS', 'TEXTJOIN', 'CONCAT', //
};

final Map<String, (int, int)> _counts = {
  for (final MapEntry(key: count, value: names) in _functions.entries)
    for (final name in names.split(' ')) name: count,
};

final RegExp _token = RegExp(
  r'\s*(?:("(?:[^"]|"")*")' // text
  r"|((?:'(?:[^']|'')+'|[\p{L}_][\p{L}\p{N}_.]*)!)" // sheet
  r'|(\$?[A-Za-z]{1,3}\$?[1-9]\d{0,6}(?![\w(]))' // cell
  r'|(\$?[A-Za-z]{1,3}:\$?[A-Za-z]{1,3}(?![\w(]))' // columns
  r'|(\d+(?:\.\d*)?(?:[eE][+-]?\d+)?|\.\d+)' // number
  r'|([A-Za-z][A-Za-z0-9.]*)' // function
  r'|(<=|>=|<>|[-+*/^&=<>(),:%]))',
  unicode: true,
);

/// Reads [source], a formula with or without the `=`, and returns it the way a
/// file has it. [sheets] are the names it may use.
///
/// Excel calls the whole file damaged when a formula in it has a mistake, so
/// every one is read completely. Throws a [DocumentProblem].
String checkedFormula(String source, Set<String> sheets) =>
    _Formula(source, {for (final name in sheets) name.toLowerCase()}).read();

enum _Kind { text, sheet, cell, columns, number, name, sign, end }

final class _Formula {
  _Formula(String source, this._sheets)
    : _source = source.trim().replaceFirst(RegExp('^='), '');

  static const int _maxLength = 4000;
  static const int _deepest = 50;
  static const Set<String> _between = {
    '+', '-', '*', '/', '^', '&', '=', '<', '>', '<=', '>=', '<>', //
  };

  final String _source;
  final Set<String> _sheets;
  final StringBuffer _out = StringBuffer();
  var _at = 0;
  var _depth = 0;
  (_Kind, String) _next = (_Kind.end, '');

  String read() {
    if (_source.length > _maxLength) throw _wrong('It is too long.');
    _advance();
    _expression();
    if (_next.$1 != _Kind.end) throw _unexpected();
    return '$_out';
  }

  DocumentProblem _wrong(String why) => DocumentProblem(
    'The formula "${_source.length > 100 ? '${_source.substring(0, 100)}…' : _source}" '
    'does not work. $why',
  );

  DocumentProblem _unexpected() => _wrong(
    _next.$1 == _Kind.end
        ? 'Something is missing at its end.'
        : 'It goes wrong at "${_next.$2}". Use cells such as B2, the names of '
              'functions in English, and commas between values.',
  );

  void _advance() {
    final rest = _source.substring(_at);
    if (rest.trim().isEmpty) {
      _next = (_Kind.end, '');
      return;
    }
    final match = _token.matchAsPrefix(_source, _at);
    if (match == null) {
      _next = (_Kind.sign, rest.trim()[0]);
      throw _unexpected();
    }
    _at = match.end;
    for (var group = 1; group <= match.groupCount; group++) {
      if (match[group] case final found?) {
        _next = (_Kind.values[group - 1], found);
      }
    }
  }

  void _take() {
    _out.write(_next.$2);
    _advance();
  }

  void _takeSign(String sign) =>
      _next == (_Kind.sign, sign) ? _take() : throw _unexpected();

  void _expression() {
    if (++_depth > _deepest) throw _wrong('It has too many brackets.');
    _value();
    while (_next.$1 == _Kind.sign && _between.contains(_next.$2)) {
      _take();
      _value();
    }
    _depth--;
  }

  void _value() {
    while (_next.$1 == _Kind.sign && const {'+', '-'}.contains(_next.$2)) {
      _take();
    }
    switch (_next) {
      case (_Kind.text || _Kind.number, _):
        _take();
      case (_Kind.sheet || _Kind.cell || _Kind.columns, _):
        _range();
      case (_Kind.name, final name):
        _function(name.toUpperCase());
      case (_Kind.sign, '('):
        _take();
        _expression();
        _takeSign(')');
      default:
        throw _unexpected();
    }
    while (_next == (_Kind.sign, '%')) {
      _take();
    }
  }

  void _range() {
    if (_next case (_Kind.sheet, final prefix)) {
      final bare = prefix.substring(0, prefix.length - 1);
      final name = bare.startsWith("'")
          ? bare.substring(1, bare.length - 1).replaceAll("''", "'")
          : bare;
      if (!_sheets.contains(name.toLowerCase())) {
        throw _wrong('This file has no sheet "$name".');
      }
      _out.write("'${name.replaceAll("'", "''")}'!");
      _advance();
    }
    if (_next.$1 == _Kind.columns) return _place();
    if (_next.$1 != _Kind.cell) throw _unexpected();
    _place();
    if (_next == (_Kind.sign, ':')) {
      _take();
      if (_next.$1 != _Kind.cell) throw _unexpected();
      _place();
    }
  }

  void _place() {
    _out.write(_next.$2.toUpperCase());
    _advance();
  }

  void _function(String name) {
    final count = _counts[name];
    if (count == null) {
      throw _wrong(
        '$name cannot be used here. Use a simpler formula, or calculate the '
        'value and write it into the cell.',
      );
    }
    _advance();
    if (_next != (_Kind.sign, '(')) {
      if (name != 'TRUE' && name != 'FALSE') throw _unexpected();
      _out.write(name);
      return;
    }
    _out.write('${_later.contains(name) ? '_xlfn.' : ''}$name');
    _take();
    var values = 0;
    while (_next != (_Kind.sign, ')')) {
      if (values > 0) _takeSign(',');
      _expression();
      values++;
    }
    _take();
    if (values < count.$1 || values > count.$2) {
      throw _wrong('$name does not take $values values.');
    }
  }
}
