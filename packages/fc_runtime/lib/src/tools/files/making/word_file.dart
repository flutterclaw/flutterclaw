import 'dart:math';

import 'package:markdown/markdown.dart' as md;

import '../documents/document_problem.dart';
import 'made_file.dart';
import 'word_styles.dart';

/// A Word file with the headings, lists, tables and links of a [markdown] text.
MadeFile makeWordFile(String markdown) {
  if (markdown.trim().isEmpty) {
    throw const DocumentProblem('There is no content for it.');
  }
  final nodes = md.Document(
    encodeHtml: false,
    extensionSet: md.ExtensionSet(
      const [
        md.FencedCodeBlockSyntax(),
        md.TableSyntax(),
        md.UnorderedListWithCheckboxSyntax(),
        md.OrderedListWithCheckboxSyntax(),
      ],
      [
        md.InlineHtmlSyntax(),
        md.StrikethroughSyntax(),
        md.AutolinkExtensionSyntax(),
      ],
    ),
  ).parse(markdown);
  return (_Word()..blocks(nodes, const _Place())).finish();
}

/// Where a block stands: how deep in lists, and whether in a quotation.
final class _Place {
  const _Place({this.depth = 0, this.isQuote = false});

  final int depth;
  final bool isQuote;

  int get level => min(depth - 1, deepestLevel);

  _Place get inList => _Place(depth: depth + 1, isQuote: isQuote);
  _Place get inQuote => _Place(depth: depth, isQuote: true);
}

/// How a piece of text looks.
final class _Look {
  const _Look({
    this.bold = false,
    this.italic = false,
    this.struck = false,
    this.code = false,
    this.link = false,
  });

  final bool bold;
  final bool italic;
  final bool struck;
  final bool code;
  final bool link;

  _Look but({bool? bold, bool? italic, bool? struck, bool? code, bool? link}) =>
      _Look(
        bold: bold ?? this.bold,
        italic: italic ?? this.italic,
        struck: struck ?? this.struck,
        code: code ?? this.code,
        link: link ?? this.link,
      );

  String properties({required bool fromRight}) => [
    if (link) '<w:rStyle w:val="Hyperlink"/>',
    if (code) codeFont,
    // Arabic and Hebrew letters have switches of their own.
    if (bold) '<w:b/><w:bCs/>',
    if (italic) '<w:i/><w:iCs/>',
    if (struck) '<w:strike/>',
    if (fromRight) '<w:rtl/>',
  ].join();
}

final class _Word {
  /// The width of the text on a page of A4, in twentieths of a point.
  static const int _pageWidth = 9026;
  static const Set<String> _schemes = {'http', 'https', 'mailto', 'tel'};
  static const Set<String> _blockTags = {
    'p', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'ul', 'ol', 'table', 'pre', //
    'blockquote', 'hr',
  };
  static final RegExp _breakTag = RegExp(r'<br\s*/?>', caseSensitive: false);

  final StringBuffer _out = StringBuffer();
  final List<PartLink> _links = [];
  final List<({int level, int start})> _numbered = [];
  var _pictures = 0;

  MadeFile finish() {
    const folder = 'word';
    PartLink part(String id, String type) =>
        (id: id, type: type, target: '$type.xml', isOutside: false);
    return MadeFile(
      officePackage(
        main: '$folder/document.xml',
        types: const {
          '$folder/document.xml': 'wordprocessingml.document.main',
          '$folder/styles.xml': 'wordprocessingml.styles',
          '$folder/numbering.xml': 'wordprocessingml.numbering',
        },
        parts: {
          '$folder/document.xml':
              '$xmlHead<w:document xmlns:w="$wordSpace" '
              'xmlns:r="$officeRelations"><w:body>$_out<w:sectPr>'
              '<w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1440" '
              'w:right="1440" w:bottom="1440" w:left="1440" w:header="708" '
              'w:footer="708" w:gutter="0"/></w:sectPr></w:body></w:document>',
          '$folder/_rels/document.xml.rels': relationsXml([
            part('styles', 'styles'),
            part('numbering', 'numbering'),
            ..._links,
          ]),
          '$folder/styles.xml': wordStyles,
          '$folder/numbering.xml': wordLists(_numbered),
        },
      ),
      [
        if (_pictures > 0)
          'Pictures cannot be put into it; their descriptions stand there '
              'instead.',
      ],
    );
  }

  void blocks(List<md.Node> nodes, _Place place) {
    for (final node in nodes) {
      if (node is md.Element) {
        _block(node, place);
      } else if (node.textContent.trim().isNotEmpty) {
        // A block of HTML, which stays as it was written.
        _paragraph([node], place);
      }
    }
  }

  void _block(md.Element block, _Place place) {
    final children = block.children ?? const [];
    switch (block.tag) {
      case 'ul' || 'ol':
        _list(block, place.inList);
      case 'blockquote':
        blocks(children, place.inQuote);
      case 'table':
        _table(block);
      case 'pre':
        final text = block.textContent;
        _write(
          _run(
            text.endsWith('\n') ? text.substring(0, text.length - 1) : text,
            const _Look(),
          ),
          text,
          place,
          style: 'Code',
        );
      case 'hr':
        _out.write(
          '<w:p><w:pPr><w:pBdr><w:bottom w:val="single" w:sz="6" '
          'w:space="1" w:color="auto"/></w:pBdr></w:pPr></w:p>',
        );
      case 'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6':
        _paragraph(children, place, style: 'Heading${block.tag[1]}');
      default:
        _paragraph(children, place);
    }
  }

  void _list(md.Element list, _Place place) {
    var number = bulletList;
    if (list.tag == 'ol') {
      _numbered.add((
        level: place.level,
        start: int.tryParse(list.attributes['start'] ?? '') ?? 1,
      ));
      number = bulletList + _numbered.length;
    }
    for (final item in list.children ?? const <md.Node>[]) {
      if (item is md.Element) _item(item, place, number);
    }
  }

  void _item(md.Element item, _Place place, int list) {
    // Only the first paragraph has the dot or the number.
    int? mark = list;
    final line = <md.Node>[];
    void endLine() {
      if (line.isEmpty) return;
      _paragraph([...line], place, list: mark);
      line.clear();
      mark = null;
    }

    for (final node in item.children ?? const <md.Node>[]) {
      if (node is! md.Element || !_blockTags.contains(node.tag)) {
        line.add(node);
        continue;
      }
      endLine();
      if (node.tag == 'p' || node.tag.startsWith(RegExp('h[1-6]'))) {
        line.addAll(node.children ?? const []);
        endLine();
      } else {
        if (mark != null) _paragraph(const [], place, list: mark);
        mark = null;
        _block(node, place);
      }
    }
    endLine();
    if (mark != null) _paragraph(const [], place, list: mark);
  }

  void _table(md.Element table) {
    final rows = [
      for (final part in table.children ?? const <md.Node>[])
        if (part is md.Element)
          for (final row in part.children ?? const <md.Node>[])
            if (row is md.Element) [...?row.children?.whereType<md.Element>()],
    ];
    final columns = rows.fold(0, (most, row) => max(most, row.length));
    if (columns == 0) return;
    final weights = [
      for (var column = 0; column < columns; column++)
        rows
            .where((row) => row.length > column)
            .fold(
              4,
              (most, row) => max(most, min(40, row[column].textContent.length)),
            ),
    ];
    final whole = weights.fold(0, (sum, weight) => sum + weight);
    final widths = [for (final weight in weights) _pageWidth * weight ~/ whole];
    final isFromRight = startsFromRight(table.textContent);
    _out.write(
      '<w:tbl><w:tblPr><w:tblStyle w:val="TableGrid"/>'
      '${isFromRight ? '<w:bidiVisual/>' : ''}'
      '<w:tblW w:w="5000" w:type="pct"/></w:tblPr><w:tblGrid>'
      '${[for (final width in widths) '<w:gridCol w:w="$width"/>'].join()}'
      '</w:tblGrid>',
    );
    for (final (index, row) in rows.indexed) {
      _out.write(
        '<w:tr>${index == 0 ? '<w:trPr><w:tblHeader/></w:trPr>' : ''}',
      );
      for (final (column, width) in widths.indexed) {
        final cell = column < row.length ? row[column] : null;
        _out.write('<w:tc><w:tcPr><w:tcW w:w="$width" w:type="dxa"/></w:tcPr>');
        _paragraph(
          cell?.children ?? const [],
          const _Place(),
          look: _Look(bold: cell?.tag == 'th'),
          side: cell?.attributes['align'],
        );
        _out.write('</w:tc>');
      }
      _out.write('</w:tr>');
    }
    // Two tables without a paragraph between them become one.
    _out.write('</w:tbl><w:p/>');
  }

  void _paragraph(
    List<md.Node> content,
    _Place place, {
    String? style,
    int? list,
    _Look look = const _Look(),
    String? side,
  }) => _write(
    _inline(content, look),
    content.map((node) => node.textContent).join(),
    place,
    style: style,
    list: list,
    side: side,
  );

  /// A paragraph with [runs], whose [text] tells the direction.
  void _write(
    String runs,
    String text,
    _Place place, {
    String? style,
    int? list,
    String? side,
  }) {
    final look =
        style ??
        (place.isQuote
            ? 'Quote'
            : place.depth > 0
            ? 'ListParagraph'
            : null);
    final indent =
        listStep * (min(place.depth, deepestLevel + 1)) +
        (place.isQuote ? listStep : 0);
    _out.write(
      [
        '<w:p><w:pPr>',
        if (look != null) '<w:pStyle w:val="$look"/>',
        if (list != null)
          '<w:numPr><w:ilvl w:val="${place.level}"/>'
              '<w:numId w:val="$list"/></w:numPr>',
        if (startsFromRight(text)) '<w:bidi/>',
        if (indent > 0)
          '<w:ind w:left="$indent"${list == null ? '' : ' w:hanging="360"'}/>',
        if (side == 'right' || side == 'center') '<w:jc w:val="$side"/>',
        '</w:pPr>$runs</w:p>',
      ].join(),
    );
  }

  String _inline(List<md.Node> nodes, _Look look) =>
      [for (final node in nodes) _piece(node, look)].join();

  String _piece(md.Node node, _Look look) {
    if (node is! md.Element) {
      return _run(node.textContent.replaceAll(_breakTag, '\n'), look);
    }
    final children = node.children ?? const [];
    switch (node.tag) {
      case 'strong':
        return _inline(children, look.but(bold: true));
      case 'em':
        return _inline(children, look.but(italic: true));
      case 'del':
        return _inline(children, look.but(struck: true));
      case 'code':
        return _run(node.textContent, look.but(code: true));
      case 'br':
        return _run('\n', look);
      case 'input':
        final isDone = node.attributes['checked'] != null;
        return _run(isDone ? '☒ ' : '☐ ', look);
      case 'img':
        _pictures++;
        return _run(node.attributes['alt'] ?? '', look);
      case 'a':
        return _link(node, look);
      default:
        return _inline(children, look);
    }
  }

  String _link(md.Element link, _Look look) {
    final children = link.children ?? const [];
    final address = Uri.tryParse(link.attributes['href'] ?? '');
    // Anything else would open a file or run something on the computer of the
    // reader, or lead nowhere.
    if (address == null || !_schemes.contains(address.scheme) || look.link) {
      return _inline(children, look);
    }
    final id = 'link${_links.length + 1}';
    _links.add((
      id: id,
      type: 'hyperlink',
      target: '$address',
      isOutside: true,
    ));
    return '<w:hyperlink r:id="$id">'
        '${_inline(children, look.but(link: true))}</w:hyperlink>';
  }

  String _run(String text, _Look look) {
    if (text.isEmpty) return '';
    final properties = look.properties(fromRight: startsFromRight(text));
    final out = StringBuffer('<w:r>');
    if (properties.isNotEmpty) out.write('<w:rPr>$properties</w:rPr>');
    for (final (index, line) in text.split('\n').indexed) {
      if (index > 0) out.write('<w:br/>');
      for (final (index, part) in line.split('\t').indexed) {
        if (index > 0) out.write('<w:tab/>');
        if (part.isEmpty) continue;
        out.write('<w:t xml:space="preserve">${xmlText(part)}</w:t>');
      }
    }
    return '${out..write('</w:r>')}';
  }
}
