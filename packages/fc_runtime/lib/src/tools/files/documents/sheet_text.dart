import 'document_problem.dart';
import 'page_writer.dart';
import 'relations.dart';
import 'sheet_formats.dart';
import 'xml_reader.dart';
import 'zip_parts.dart';

/// The sheets of an Excel file as tables, with the results of formulas and with
/// dates written as dates.
void readWorkbook(ZipParts zip, PageWriter out) {
  final main = mainPartOf(zip, fallback: 'xl/workbook.xml');
  final workbook = zip.text(main);
  if (workbook == null) throw const DocumentProblem('It has no sheets.');
  final relations = relationsOf(zip, main);
  String? partOf(String type) => relations.values
      .where((relation) => relation.type == type)
      .firstOrNull
      ?.target;
  var startsIn1904 = false;
  final sheets = <({String name, String part, bool isHidden})>[];
  for (final event in readXml(workbook)) {
    if (event is! XmlOpen) continue;
    if (event.name == 'workbookPr') {
      startsIn1904 = const {'1', 'true'}.contains(event['date1904']);
    } else if (event.name == 'sheet') {
      final part = relations[event['id']];
      if (part == null || part.type != 'worksheet') continue;
      sheets.add((
        name: event['name'] ?? '',
        part: part.target,
        isHidden: (event['state'] ?? 'visible') != 'visible',
      ));
    }
  }
  final strings = _sharedStrings(
    zip.text(partOf('sharedStrings') ?? 'xl/sharedStrings.xml'),
    maxChars: out.maxChars * 4,
  );
  final formats = SheetFormats.read(
    zip.text(partOf('styles') ?? 'xl/styles.xml'),
    startsIn1904: startsIn1904,
  );
  for (final sheet in sheets) {
    if (out.isFull) return;
    final source = zip.text(sheet.part);
    if (source == null) continue;
    out
      ..gap()
      ..line('## Sheet "${sheet.name}"${sheet.isHidden ? ' (hidden)' : ''}');
    _Sheet(strings, formats, out).read(source);
  }
}

List<String> _sharedStrings(String? source, {required int maxChars}) {
  final strings = <String>[];
  if (source == null) return strings;
  final current = StringBuffer();
  var isText = false;
  var inReading = false;
  var length = 0;
  for (final event in readXml(source)) {
    switch (event) {
      case XmlOpen(name: 'si'):
        current.clear();
        if (event.isEmpty) strings.add('');
      case XmlOpen(name: 't', isEmpty: false):
        isText = !inReading;
      // How a Japanese word is pronounced stands next to it.
      case XmlOpen(name: 'rPh', isEmpty: false):
        inReading = true;
      case XmlClose(name: 'rPh'):
        inReading = false;
      case XmlClose(name: 't'):
        isText = false;
      case XmlClose(name: 'si'):
        // The places stay right when there is no room for the text.
        strings.add(length < maxChars ? '$current' : '…');
        length += current.length;
      case XmlText(:final text) when isText:
        current.write(text);
      default:
    }
  }
  return strings;
}

final class _Sheet {
  _Sheet(this._strings, this._formats, this._out);

  /// Cells further to the right are left out: one of them would fill its row
  /// with thousands of empty ones.
  static const int _maxColumns = 256;

  final List<String> _strings;
  final SheetFormats _formats;
  final PageWriter _out;

  void read(String source) {
    var row = <String>[];
    var column = -1;
    var type = '';
    var style = 0;
    var isValue = false;
    var lastRow = 0;
    var wasWider = false;
    final value = StringBuffer();
    final formula = StringBuffer();
    var isFormula = false;

    void endCell() {
      final text = value.isEmpty
          // Programs that write files do not calculate.
          ? (formula.isEmpty ? '' : '=$formula')
          : _valueOf('$value', type, style);
      value.clear();
      formula.clear();
      if (text.isEmpty) return;
      if (column >= _maxColumns) {
        wasWider = true;
        return;
      }
      while (row.length < column) {
        row.add('');
      }
      row.add(text);
    }

    for (final event in readXml(source)) {
      if (_out.isFull) break;
      switch (event) {
        case XmlOpen(name: 'row'):
          final number = int.tryParse(event['r'] ?? '') ?? lastRow + 1;
          if (number > lastRow + 1 && lastRow > 0) _out.gap();
          lastRow = number;
          row = [];
          column = -1;
        case XmlOpen(name: 'c'):
          column = _columnOf(event['r']) ?? column + 1;
          type = event['t'] ?? 'n';
          style = int.tryParse(event['s'] ?? '') ?? 0;
          value.clear();
          formula.clear();
        case XmlOpen(name: 'f', isEmpty: false):
          isFormula = true;
        case XmlClose(name: 'f'):
          isFormula = false;
        case XmlText(:final text) when isFormula:
          formula.write(text);
        case XmlOpen(name: 'v' || 't', isEmpty: false):
          isValue = true;
        case XmlClose(name: 'v' || 't'):
          isValue = false;
        case XmlText(:final text) when isValue:
          value.write(text);
        case XmlClose(name: 'c'):
          endCell();
        case XmlClose(name: 'row'):
          if (row.isNotEmpty) _out.line(tableRow(row));
        // Print settings and the like.
        case XmlClose(name: 'sheetData'):
          if (wasWider) {
            _out.line('[Only the first $_maxColumns columns are shown.]');
          }
          return;
        default:
      }
    }
  }

  String _valueOf(String raw, String type, int style) => switch (type) {
    's' => switch (int.tryParse(raw.trim())) {
      final index? when index >= 0 && index < _strings.length =>
        _strings[index],
      _ => '',
    },
    'b' => raw.trim() == '1' ? 'TRUE' : 'FALSE',
    'n' => _formats.write(raw.trim(), style),
    _ => raw,
  };

  /// `AB12` is column 27.
  static int? _columnOf(String? reference) {
    if (reference == null) return null;
    var column = 0;
    for (final unit in reference.codeUnits.take(4)) {
      if (unit < 0x41 || unit > 0x5a) break;
      column = column * 26 + unit - 0x40;
    }
    return column == 0 ? null : column - 1;
  }
}
