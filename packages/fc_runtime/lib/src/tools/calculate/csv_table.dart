/// A record of a CSV file. With line breaks inside of quotation marks it goes
/// from [line] to [lastLine].
typedef CsvRow = ({
  int line,
  int lastLine,
  List<String> fields,

  /// Whether a quotation mark stands where none can. What is in which column,
  /// and where the record ends, is then a guess.
  bool isBroken,
});

/// Reads the records of [text]. Empty lines are left out, and at most
/// [maxRows] are read.
///
/// `openLine` is the line of a quotation mark that is never closed: it takes
/// everything after it into one field, so the file cannot be used.
({List<CsvRow> rows, int? openLine}) readCsv(
  String text, {
  required String delimiter,
  int? maxRows,
}) {
  const quote = 0x22;
  const lineFeed = 0x0a;
  const carriageReturn = 0x0d;
  final separator = delimiter.codeUnitAt(0);
  final rows = <CsvRow>[];
  var fields = <String>[];
  var line = 1;
  var firstLine = 1;
  var isBroken = false;
  var at = 0;
  while (at < text.length && (maxRows == null || rows.length < maxRows)) {
    final String field;
    if (text.codeUnitAt(at) == quote) {
      final openLine = line;
      final out = StringBuffer();
      var from = ++at;
      while (true) {
        if (at >= text.length) return (rows: rows, openLine: openLine);
        final unit = text.codeUnitAt(at);
        if (unit == lineFeed) line++;
        if (unit != quote) {
          at++;
          continue;
        }
        out.write(text.substring(from, at));
        at++;
        if (at >= text.length || text.codeUnitAt(at) != quote) break;
        // Two of them stand for one.
        from = at++;
      }
      field = out.toString();
    } else {
      field = '';
    }
    final from = at;
    while (at < text.length) {
      final unit = text.codeUnitAt(at);
      if (unit == separator || unit == lineFeed || unit == carriageReturn) {
        break;
      }
      at++;
    }
    final rest = text.substring(from, at);
    if (from > 0 && text.codeUnitAt(from - 1) == quote && rest.trim() != '') {
      isBroken = true;
    }
    fields.add('$field$rest');
    final end = at < text.length ? text.codeUnitAt(at) : lineFeed;
    at++;
    if (end == separator) {
      // A record can end with an empty field at the very end of the file.
      if (at < text.length) continue;
      fields.add('');
    }
    if (end == carriageReturn &&
        at < text.length &&
        text.codeUnitAt(at) == lineFeed) {
      at++;
    }
    if (fields.length > 1 || fields.single.trim().isNotEmpty) {
      rows.add((
        line: firstLine,
        lastLine: line,
        fields: fields,
        isBroken: isBroken,
      ));
    }
    fields = [];
    isBroken = false;
    firstLine = ++line;
  }
  return (rows: rows, openLine: null);
}

const List<String> _delimiters = [',', ';', '\t'];

/// Banks write a few lines about the account before the names of the columns.
const int _headRows = 30;

/// A column is the same one in capitals.
String plainName(String name) => name.trim().toLowerCase();

typedef CsvHead = ({String delimiter, int index, List<String> columns});

/// Finds the row with the names of the columns: the first that has all of
/// [needed]. With [needed] missing it is the one with most columns, which an
/// explanation can list. Null for a file without rows.
CsvHead? findHead(String text, Iterable<String> needed) {
  final names = {for (final name in needed) plainName(name)};
  CsvHead? widest;
  CsvHead? found;
  for (final delimiter in _delimiters) {
    final rows = readCsv(text, delimiter: delimiter, maxRows: _headRows).rows;
    for (final (index, row) in rows.indexed) {
      final head = (delimiter: delimiter, index: index, columns: row.fields);
      final width = row.fields.length;
      if (width > (widest?.columns.length ?? 0)) widest = head;
      if (names.isNotEmpty &&
          width > (found?.columns.length ?? 0) &&
          row.fields.map(plainName).toSet().containsAll(names)) {
        found = head;
        break;
      }
    }
  }
  return found ?? widest;
}
