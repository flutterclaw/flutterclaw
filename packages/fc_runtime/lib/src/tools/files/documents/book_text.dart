import 'package:path/path.dart' as p;

import 'document_problem.dart';
import 'page_writer.dart';
import 'xml_reader.dart';
import 'zip_parts.dart';

/// The text of an EPUB book, chapter by chapter in reading order.
void readBook(ZipParts zip, PageWriter out) {
  final container = zip.text('META-INF/container.xml') ?? '';
  final package = [
    for (final event in readXml(container))
      if (event is XmlOpen && event.name == 'rootfile') ?event['full-path'],
  ].firstOrNull;
  final source = package == null ? null : zip.text(package);
  if (source == null) throw const DocumentProblem('It is not a whole book.');
  final folder = p.posix.dirname(package!);
  final files = <String, String>{};
  final order = <String>[];
  for (final event in readXml(source)) {
    if (event is! XmlOpen) continue;
    if (event.name == 'item') {
      if ((event['id'], event['href']) case (final id?, final href?)) {
        files[id] = p.posix.normalize(p.posix.join(folder, _decoded(href)));
      }
    } else if (event.name == 'itemref') {
      if (event['idref'] case final id?) order.add(id);
    }
  }
  if (zip.has('META-INF/encryption.xml') &&
      (zip.text('META-INF/encryption.xml') ?? '').contains('.xhtml')) {
    throw const DocumentProblem('It is protected against copying.');
  }
  for (final id in order) {
    if (out.isFull) return;
    final page = zip.text(files[id] ?? '');
    if (page == null) continue;
    out.gap();
    _write(page, out);
  }
}

/// The pages of a book are XML, so no lenient HTML parser is needed.
void _write(String page, PageWriter out) {
  final line = StringBuffer();
  var prefix = '';
  var skipped = 0;
  var cells = 0;

  void end() {
    final text = '$line'.replaceAll(RegExp(r'[ \t\r\n]+'), ' ').trim();
    line.clear();
    if (text.isNotEmpty) {
      if (prefix.startsWith('#')) out.gap();
      out.line('$prefix$text');
    }
    prefix = '';
  }

  for (final event in readXml(page)) {
    if (out.isFull) return;
    switch (event) {
      case XmlOpen(name: 'head' || 'script' || 'style', isEmpty: false):
        skipped++;
      case XmlClose(name: 'head' || 'script' || 'style'):
        if (skipped > 0) skipped--;
      case XmlText(:final text):
        if (skipped == 0) line.write(text);
      case XmlOpen(:final name):
        if (_isCell(name) && !event.isEmpty) {
          cells++;
          line.write(' | ');
        } else if (cells > 0) {
          line.write(' ');
        } else if (_blocks.contains(name)) {
          end();
        }
        if (_heading.hasMatch(name)) {
          prefix = '${'#' * int.parse(name.substring(1))} ';
        } else if (name == 'li') {
          prefix = '- ';
        }
      case XmlClose(:final name):
        if (_isCell(name)) {
          if (cells > 0) cells--;
        } else if (cells == 0 && _blocks.contains(name)) {
          end();
        }
    }
  }
  end();
}

bool _isCell(String name) => name == 'td' || name == 'th';

final RegExp _heading = RegExp(r'^h[1-6]$');

const Set<String> _blocks = {
  'p', 'div', 'section', 'article', 'blockquote', 'pre', 'li', 'ul', 'ol', //
  'tr', 'table', 'br', 'hr', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'dt', 'dd',
};

String _decoded(String href) {
  try {
    return Uri.decodeComponent(href);
  } on ArgumentError {
    return href;
  }
}
