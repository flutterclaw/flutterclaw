import 'package:path/path.dart' as p;

import 'document_problem.dart';
import 'page_writer.dart';
import 'relations.dart';
import 'xml_reader.dart';
import 'zip_parts.dart';

/// The text of a Word document: headings, lists and tables as Markdown,
/// footnotes at the end. Text that was deleted with changes tracked is left out.
void readWord(ZipParts zip, PageWriter out) {
  final main = mainPartOf(zip, fallback: 'word/document.xml');
  final body = zip.text(main);
  if (body == null) throw const DocumentProblem('It has no text part.');
  final folder = p.posix.dirname(main);
  final prefixes = _prefixesIn(zip.text('$folder/styles.xml') ?? '');
  _write(body, out, prefixes);
  for (final notes in const ['footnotes.xml', 'endnotes.xml']) {
    final source = zip.text('$folder/$notes');
    if (source == null || out.isFull) continue;
    final text = PageWriter(out.maxChars);
    _write(source, text, prefixes);
    if ('$text'.isEmpty) continue;
    out
      ..gap()
      ..line(notes == 'footnotes.xml' ? '## Footnotes' : '## Endnotes');
    '$text'.split('\n').forEach(out.line);
  }
}

/// What stands before a paragraph, by the id of its style. The ids are in the language of the
/// program that wrote the file, the names are not.
Map<String, String> _prefixesIn(String styles) {
  final prefixes = <String, String>{};
  var id = '';
  for (final event in readXml(styles)) {
    if (event is! XmlOpen) continue;
    if (event.name == 'style') {
      id = event['styleId'] ?? '';
    } else if (event.name == 'name' && id.isNotEmpty) {
      final name = (event['val'] ?? '').toLowerCase();
      final level = name == 'title'
          ? 1
          : int.tryParse(
              RegExp(r'^heading ([1-6])$').firstMatch(name)?[1] ?? '',
            );
      if (level != null) prefixes[id] = '${'#' * level} ';
      if (name.startsWith('list ')) prefixes[id] = '- ';
    }
  }
  return prefixes;
}

void _write(String source, PageWriter out, Map<String, String> prefixes) {
  final paragraph = StringBuffer();
  var prefix = '';
  // Cells of the open rows, the innermost table last.
  final rows = <List<StringBuffer>>[];
  var textDepth = 0;
  var skipped = 0;

  void endParagraph() {
    final text = '$paragraph'.trim();
    paragraph.clear();
    if (rows.lastOrNull?.lastOrNull case final cell?) {
      if (text.isEmpty) return;
      if (cell.isNotEmpty) cell.write(' ');
      cell.write(text);
      return;
    }
    if (text.isEmpty) {
      out.gap();
    } else {
      if (prefix.startsWith('#')) out.gap();
      out.line('$prefix$text');
    }
  }

  for (final event in readXml(source)) {
    if (out.isFull) return;
    switch (event) {
      // Both hold the same text once more, for programs that know less.
      case XmlOpen(name: 'Fallback', isEmpty: false):
        skipped++;
      case XmlClose(name: 'Fallback'):
        if (skipped > 0) skipped--;
      case _ when skipped > 0:
        break;
      case XmlOpen(:final name):
        switch (name) {
          case 'p':
            prefix = '';
          case 't' when !event.isEmpty:
            textDepth++;
          case 'tab':
            paragraph.write('\t');
          case 'br' || 'cr':
            paragraph.write('\n');
          case 'noBreakHyphen':
            paragraph.write('-');
          case 'pStyle':
            prefix = prefixes[event['val']] ?? '';
          case 'numPr' when prefix.isEmpty:
            prefix = '- ';
          case 'tr' when !event.isEmpty:
            rows.add([]);
          case 'tc' when !event.isEmpty:
            rows.lastOrNull?.add(StringBuffer());
        }
      case XmlClose(:final name):
        switch (name) {
          case 't':
            if (textDepth > 0) textDepth--;
          case 'p':
            endParagraph();
          case 'tr' when rows.isNotEmpty:
            final row = tableRow([
              for (final cell in rows.removeLast()) '$cell',
            ]);
            final outer = rows.lastOrNull?.lastOrNull;
            if (outer == null) {
              out.line(row);
            } else {
              outer.write(' $row');
            }
          case 'tbl' when rows.isEmpty:
            out.gap();
        }
      case XmlText(:final text):
        if (textDepth > 0) paragraph.write(text);
    }
  }
  // What a file that was cut off had still open.
  if (paragraph.isNotEmpty) endParagraph();
}
