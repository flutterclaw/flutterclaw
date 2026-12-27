import 'dart:math';

import 'document_problem.dart';
import 'page_writer.dart';
import 'xml_reader.dart';
import 'zip_parts.dart';

/// The text of an OpenDocument file: a text, a sheet or slides.
void readOpenDocument(ZipParts zip, PageWriter out) {
  if (zip.text('META-INF/manifest.xml')?.contains('encryption-data') ?? false) {
    throw const DocumentProblem('It is protected with a password.');
  }
  final source = zip.text('content.xml');
  if (source == null) throw const DocumentProblem('It has no text part.');
  _OpenDocument(out).read(source);
}

final class _OpenDocument {
  _OpenDocument(this._out);

  static const int _maxColumns = 256;

  /// Sheets say "a million more empty rows" in one element.
  static const int _maxRepeats = 100;

  /// Deleted text, which is kept at the start, comments and page numbers.
  static const Set<String> _notText = {
    'tracked-changes',
    'annotation',
    'page-number',
  };

  final PageWriter _out;
  final StringBuffer _text = StringBuffer();
  List<String>? _row;
  StringBuffer? _cell;
  int _cellRepeats = 1;
  int _rowRepeats = 1;
  int _paragraphs = 0;
  int _skipped = 0;
  String _prefix = '';
  int _listDepth = 0;

  void read(String source) {
    for (final event in readXml(source)) {
      if (_out.isFull) return;
      switch (event) {
        case XmlOpen(:final name):
          if (_notText.contains(name)) {
            if (!event.isEmpty) _skipped++;
          } else if (_skipped == 0) {
            _open(event);
          }
        case XmlClose(:final name):
          if (_notText.contains(name)) {
            if (_skipped > 0) _skipped--;
          } else if (_skipped == 0) {
            _close(name);
          }
        case XmlText(:final text):
          if (_skipped == 0 && _paragraphs > 0) {
            // Line breaks in the source are not line breaks in the text.
            _text.write(text.replaceAll(RegExp(r'\s+'), ' '));
          }
      }
    }
  }

  void _open(XmlOpen event) {
    switch (event.name) {
      case 'p' || 'h' when event.isEmpty:
        if (_cell == null) _out.gap();
      case 'p':
        _paragraphs++;
        _prefix = _listDepth > 0 ? '- ' : '';
      case 'h':
        _paragraphs++;
        final level = int.tryParse(event['outline-level'] ?? '') ?? 1;
        _prefix = '${'#' * level.clamp(1, 6)} ';
      case 's':
        final count = int.tryParse(event['c'] ?? '') ?? 1;
        _text.write(' ' * count.clamp(1, 200));
      case 'tab':
        _text.write('\t');
      case 'line-break':
        _text.write('\n');
      case 'list' when !event.isEmpty:
        _listDepth++;
      case 'table' when event['name'] != null && !event.isEmpty:
        _out
          ..gap()
          ..line('## Table "${event['name']}"');
      case 'page' when !event.isEmpty:
        _out
          ..gap()
          ..line('## Slide "${event['name'] ?? ''}"');
      case 'notes' when !event.isEmpty:
        _out.line('Notes:');
      case 'table-row' when !event.isEmpty:
        _row = [];
        _rowRepeats = _repeatsOf(event, 'number-rows-repeated');
      case 'table-cell' || 'covered-table-cell':
        _cell = StringBuffer();
        _cellRepeats = _repeatsOf(event, 'number-columns-repeated');
        if (event.isEmpty) _endCell();
    }
  }

  void _close(String name) {
    switch (name) {
      case 'p' || 'h':
        if (_paragraphs > 0) _paragraphs--;
        final text = '$_text'.trim();
        _text.clear();
        if (_cell case final cell?) {
          if (text.isNotEmpty) cell.write(cell.isEmpty ? text : ' $text');
        } else if (text.isEmpty) {
          _out.gap();
        } else {
          if (_prefix.startsWith('#')) _out.gap();
          _out.line('$_prefix$text');
        }
      case 'list':
        if (_listDepth > 0) _listDepth--;
      case 'table-cell' || 'covered-table-cell':
        _endCell();
      case 'table-row':
        final row = _row ?? const <String>[];
        _row = null;
        final last = row.lastIndexWhere((cell) => cell.isNotEmpty);
        if (last < 0) {
          _out.gap();
          return;
        }
        final line = tableRow(row.take(last + 1));
        for (var i = 0; i < _rowRepeats; i++) {
          _out.line(line);
        }
      case 'table':
        _out.gap();
    }
  }

  void _endCell() {
    final text = '${_cell ?? ''}';
    _cell = null;
    final row = _row;
    if (row == null) return;
    final room = min(_cellRepeats, _maxColumns - row.length);
    for (var i = 0; i < room; i++) {
      row.add(text);
    }
  }

  static int _repeatsOf(XmlOpen event, String name) =>
      (int.tryParse(event[name] ?? '') ?? 1).clamp(1, _maxRepeats);
}
