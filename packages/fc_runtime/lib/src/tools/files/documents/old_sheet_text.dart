import 'dart:typed_data';

import 'document_problem.dart';
import 'old_document_text.dart';
import 'old_sheet_records.dart';
import 'page_writer.dart';
import 'sheet_formats.dart';

/// The sheets of a workbook of Excel until 2003 as tables, like those of a newer
/// one: with the stored results of formulas and with dates written as dates.
///
/// [stream] is a list of records. The first ones belong to the whole workbook,
/// and say where those of each sheet begin.
void readOldWorkbook(Uint8List stream, PageWriter out) {
  final first = recordsOf(stream, 0).firstOrNull;
  if (first == null || first.type != _begin) {
    throw const DocumentProblem('It is damaged.');
  }
  final isUnicode = first.reader().u16() >= 0x600;
  final sheets = <({String name, int start, bool isHidden})>[];
  final formats = <int, String>{};
  final styles = <int>[];
  var strings = const <String>[];
  var startsIn1904 = false;
  for (final record in recordsOf(stream, 0)) {
    final data = record.reader();
    switch (record.type) {
      case 0x2f: // FILEPASS
        throw passwordProblem;
      case 0x22: // DATEMODE
        startsIn1904 = data.u16() == 1;
      case 0x85: // BOUNDSHEET
        final start = data.u32();
        final isHidden = data.u8() & 3 != 0;
        // The others are charts and macros.
        if (data.u8() != 0) continue;
        final name = data.text(data.u8(), isUnicode: isUnicode);
        sheets.add((name: name, start: start, isHidden: isHidden));
      case 0x41e: // FORMAT
        formats[data.u16()] = data.text(
          isUnicode ? data.u16() : data.u8(),
          isUnicode: isUnicode,
        );
      case 0xe0: // XF
        data.skip(2);
        styles.add(data.u16());
      case 0xfc: // SST
        strings = _sharedStrings(data, maxChars: out.maxChars * 4);
    }
    if (record.type == _end) break;
  }
  if (sheets.isEmpty) throw const DocumentProblem('It has no sheets.');
  final numbers = SheetFormats(styles, formats, startsIn1904: startsIn1904);
  for (final sheet in sheets) {
    if (out.isFull) return;
    out
      ..gap()
      ..line('## Sheet "${sheet.name}"${sheet.isHidden ? ' (hidden)' : ''}');
    _OldSheet(
      strings,
      numbers,
      isUnicode: isUnicode,
      maxChars: out.maxChars,
    ).read(stream, sheet.start, out);
  }
}

const int _begin = 0x809;
const int _end = 0x0a;

List<String> _sharedStrings(RecordReader data, {required int maxChars}) {
  final strings = <String>[];
  data.skip(4);
  final count = data.u32();
  var length = 0;
  while (strings.length < count && !data.isAtEnd) {
    final text = data.richText();
    // The places stay right when there is no room for the text.
    strings.add(length < maxChars ? text : '…');
    length += text.length;
  }
  return strings;
}

final class _OldSheet {
  _OldSheet(
    this._strings,
    this._formats, {
    required this._isUnicode,
    required this._maxChars,
  });

  /// More columns than this the format does not have.
  static const int _maxColumns = 256;

  final List<String> _strings;
  final SheetFormats _formats;
  final bool _isUnicode;
  final int _maxChars;

  /// The texts by row and column: a program may write them in any order.
  final Map<int, Map<int, String>> _rows = {};
  int _chars = 0;

  /// The cell whose result, a text, comes in a record of its own.
  ({int row, int column})? _waiting;

  /// Programs that write files do not calculate, and store an empty text with
  /// every formula. Excel does so only where that is the result.
  final List<({int row, int column})> _blank = [];
  bool _hasResults = false;

  void read(Uint8List stream, int start, PageWriter out) {
    // A chart inside the sheet has records of its own, with a beginning and an
    // end, and copies of the numbers it shows.
    var depth = 0;
    for (final record in recordsOf(stream, start)) {
      if (record.type == _begin) {
        depth++;
      } else if (record.type == _end) {
        if (--depth <= 0) break;
      } else if (depth == 1) {
        _readCells(record);
        // There is no room for more.
        if (_chars >= _maxChars) break;
      }
    }
    if (!_hasResults) {
      for (final (:row, :column) in _blank) {
        _put(row, column, '[formula without a result]');
      }
    }
    var last = -1;
    for (final row in _rows.keys.toList()..sort()) {
      if (out.isFull) return;
      if (last >= 0 && row > last + 1) out.gap();
      last = row;
      final cells = _rows[row]!;
      final width = cells.keys.reduce((a, b) => a > b ? a : b) + 1;
      out.line(tableRow([for (var i = 0; i < width; i++) cells[i] ?? '']));
    }
  }

  void _readCells(SheetRecord record) {
    final data = record.reader();
    switch (record.type) {
      case 0xfd: // LABELSST
        final (:row, :column, style: _) = _placeIn(data);
        final index = data.u32();
        if (index < _strings.length) _put(row, column, _strings[index]);
      case 0x204 || 0xd6: // LABEL, RSTRING
        final (:row, :column, style: _) = _placeIn(data);
        _put(row, column, data.text(data.u16(), isUnicode: _isUnicode));
      case 0x203: // NUMBER
        final (:row, :column, :style) = _placeIn(data);
        _put(row, column, _formats.writeNumber(data.f64(), style));
      case 0x27e: // RK
        final (:row, :column, :style) = _placeIn(data);
        _put(row, column, _formats.writeNumber(data.packedNumber(), style));
      case 0xbd: // MULRK
        final row = data.u16();
        var column = data.u16();
        // The last column stands at the end.
        while (data.left >= 8) {
          final style = data.u16();
          final number = data.packedNumber();
          _put(row, column++, _formats.writeNumber(number, style));
        }
      case 0x205: // BOOLERR
        final (:row, :column, style: _) = _placeIn(data);
        final value = data.u8();
        _put(row, column, data.u8() == 0 ? _boolean(value) : _error(value));
      case 0x06: // FORMULA
        _readResult(data);
      case 0x207: // STRING
        if (_waiting case (:final row, :final column)) {
          _put(row, column, data.text(data.u16(), isUnicode: _isUnicode));
        }
        _waiting = null;
    }
  }

  ({int row, int column, int style}) _placeIn(RecordReader data) =>
      (row: data.u16(), column: data.u16(), style: data.u16());

  /// The result that the program stored with a formula. What is no number has a
  /// mark where the number would have its sign.
  void _readResult(RecordReader data) {
    final (:row, :column, :style) = _placeIn(data);
    final result = data.bytes(8);
    _waiting = null;
    if (result[6] != 0xff || result[7] != 0xff) {
      final number = ByteData.sublistView(result).getFloat64(0, Endian.little);
      _hasResults = true;
      return _put(row, column, _formats.writeNumber(number, style));
    }
    switch (result[0]) {
      case 0:
        _waiting = (row: row, column: column);
      case 1:
        _put(row, column, _boolean(result[2]));
      case 2:
        _put(row, column, _error(result[2]));
      case 3:
        _blank.add((row: row, column: column));
        return;
    }
    _hasResults = true;
  }

  void _put(int row, int column, String text) {
    if (text.isEmpty || column >= _maxColumns) return;
    (_rows[row] ??= {})[column] = text;
    _chars += text.length;
  }

  static String _boolean(int value) => value == 0 ? 'FALSE' : 'TRUE';

  static String _error(int value) => switch (value) {
    0x00 => '#NULL!',
    0x07 => '#DIV/0!',
    0x0f => '#VALUE!',
    0x17 => '#REF!',
    0x1d => '#NAME?',
    0x24 => '#NUM!',
    _ => '#N/A',
  };
}
