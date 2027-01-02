import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

import '../text_window.dart';
import 'html_links.dart';
import 'html_noise.dart';

/// The readable part of a web page.
final class PageText {
  const PageText({
    required this.title,
    required this.markdown,
    this.sizes = (shown: 0, hidden: 0),
  });

  final String title;
  final String markdown;
  final PageSizes sizes;
}

/// A page and the address it came from.
typedef PageSource = ({String html, Uri base});

/// Finds the main text of an HTML page and writes it as Markdown.
///
/// What a visitor does not see is left out: scripts, menus, and elements that
/// are hidden, which is also where text meant only for machines is put.
///
/// Pages can be made to take very long. Run this in an isolate that can be
/// killed.
PageText readPage(PageSource source) => _readHtml(source, isLetter: false);

/// All of an email in HTML, as Markdown. Nothing in it is a menu, so only what
/// the reader does not see is left out.
PageText readLetter(PageSource source) => _readHtml(source, isLetter: true);

/// What the reader of a letter in HTML sees of it, as elements. Null when there
/// is nothing.
Element? visibleLetter(String source) {
  final body = html.parse(_withoutPiledFormatting(source)).body;
  if (body != null) removeNoise(body, isLetter: true);
  return body;
}

PageText _readHtml(PageSource source, {required bool isLetter}) {
  final base = source.base;
  final document = html.parse(_withoutPiledFormatting(source.html));
  final title =
      document
          .querySelector('meta[property="og:title"]')
          ?.attributes['content'] ??
      document.querySelector('title')?.text ??
      '';
  final declared = document.querySelector('base')?.attributes['href'];
  final resolved = declared == null
      ? base
      : (Uri.tryParse(declared) == null ? base : base.resolve(declared));
  PageLinks linksOf(Element element) => isLetter
      ? PageLinks.ofLetter(resolved)
      : PageLinks.ofPage(element, resolved);
  final body = document.body;
  if (body == null) return PageText(title: flat(title), markdown: '');
  final sizes = removeNoise(body, isLetter: isLetter);
  final main = isLetter ? body : _mainOf(body);
  var markdown = _Writer(linksOf(main)).write(main);
  if (markdown.length < 200 && main != body) {
    // The guess was wrong. Rather too much than nothing.
    markdown = _Writer(linksOf(body)).write(body);
  }
  return PageText(title: flat(title), markdown: markdown, sizes: sizes);
}

/// Formatting that is not closed goes on in every following paragraph, so a
/// small page can stand for billions of elements. Where that may happen the
/// formatting is given up; only the emphasis is lost.
String _withoutPiledFormatting(String source) {
  final kinds = <String>{};
  var elements = 0;
  for (final tag in _startTag.allMatches(source)) {
    elements++;
    if (tag[1] == null) continue;
    // The parser keeps up to three open elements that are the same.
    final end = source.indexOf('>', tag.start);
    kinds.add(source.substring(tag.start, end < 0 ? source.length : end));
    if (kinds.length > _maxFormattingKinds) break;
  }
  final isPiled =
      kinds.length > _maxFormattingKinds ||
      3 * kinds.length * elements > _maxElements;
  return isPiled
      ? source.replaceAllMapped(_formattingTag, (tag) => '${tag[1]}span')
      : source;
}

const String _formattingNames =
    'b|big|code|em|font|i|nobr|s|small|strike|strong|tt|u';
const int _maxFormattingKinds = 300;
const int _maxElements = 1000000;
final RegExp _startTag = RegExp(
  '<(?:($_formattingNames)(?=[\\s/>])|[a-z])',
  caseSensitive: false,
);
final RegExp _formattingTag = RegExp(
  '(</?)(?:$_formattingNames)(?=[\\s/>])',
  caseSensitive: false,
);

/// Lists and quotes repeat their indentation on every line and at every level,
/// so what they hold needs a limit.
const int _maxBlockLength = 2000000;

/// Tables with more columns are not filled up to the same width.
const int _maxFilledColumns = 50;

/// The element that holds the article: marked as such, or the one whose own
/// paragraphs have the most text that is not in links.
Element _mainOf(Element body) {
  final marked = [
    ...body.querySelectorAll('article'),
    ...body.querySelectorAll('main'),
    ...body.querySelectorAll('[role="main"]'),
  ];
  final total = body.text.trim().length;
  Element? best;
  var bestSize = 0;
  for (final element in marked) {
    final size = element.text.trim().length;
    if (size > bestSize) {
      best = element;
      bestSize = size;
    }
  }
  if (best != null && bestSize * 4 > total) return best;

  final scores = <Element, double>{};
  for (final paragraph in body.querySelectorAll('p, pre, blockquote, td')) {
    final size = paragraph.text.trim().length;
    if (size < 40) continue;
    final linked = paragraph
        .querySelectorAll('a')
        .fold(0, (sum, link) => sum + link.text.trim().length);
    final score = (size - linked).toDouble();
    final parent = paragraph.parent;
    if (parent == null) continue;
    scores[parent] = (scores[parent] ?? 0) + score;
    final grandparent = parent.parent;
    if (grandparent != null) {
      scores[grandparent] = (scores[grandparent] ?? 0) + score / 2;
    }
  }
  if (scores.isEmpty) return body;
  final winner = scores.entries
      .reduce((a, b) => a.value >= b.value ? a : b)
      .key;
  // A page made of many short parts has no single article.
  return winner.text.trim().length * 3 < total ? body : winner;
}

final class _Writer {
  _Writer(this._links);

  final PageLinks _links;

  String write(Element element) => _block(element, 0)
      .replaceAll(RegExp(r'(?<![ \t])[ \t]+\n'), '\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();

  /// Children as blocks separated by blank lines; text between them forms
  /// paragraphs.
  String _block(Element element, int depth) {
    if (depth > maxPageDepth) return '';
    final out = StringBuffer();
    final line = StringBuffer();
    void endLine() {
      final text = line.toString().replaceAll(RegExp(r'[ \t]+'), ' ').trim();
      line.clear();
      if (text.isNotEmpty) out.write('$text\n\n');
    }

    for (final node in element.nodes) {
      if (node is Element && _isBlock(node)) {
        endLine();
        final text = _blockElement(node, depth + 1);
        if (text.trim().isNotEmpty) out.write('$text\n\n');
      } else {
        line.write(_inline(node, depth + 1));
      }
    }
    endLine();
    return safeHead(out.toString().trimRight(), _maxBlockLength);
  }

  static const Set<String> _blocks = {
    'address', 'article', 'blockquote', 'body', 'center', 'dd', 'details', //
    'div', 'dl', 'dt', 'fieldset', 'figcaption', 'figure', 'h1', 'h2', 'h3',
    'h4', 'h5', 'h6', 'header', 'hr', 'li', 'main', 'ol', 'p', 'pre',
    'section', 'summary', 'table', 'tbody', 'tr', 'ul',
  };

  static bool _isBlock(Element element) =>
      _blocks.contains(element.localName) ||
      element.children.any((child) => _blocks.contains(child.localName));

  String _blockElement(Element element, int depth) {
    switch (element.localName) {
      case 'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6':
        final text = flat(_inlineChildren(element, depth));
        final level = int.parse(element.localName!.substring(1));
        return text.isEmpty ? '' : '${'#' * level} $text';
      case 'hr':
        return '---';
      case 'pre':
        final code = element.text.replaceAll('\r\n', '\n').trimRight();
        final fence = code.contains('```') ? '````' : '```';
        final language = RegExp(r'language-([\w+-]+)').firstMatch(
          '${element.attributes['class'] ?? ''} '
          '${element.querySelector('code')?.attributes['class'] ?? ''}',
        )?[1];
        return code.trim().isEmpty
            ? ''
            : '$fence${language ?? ''}\n$code\n$fence';
      case 'blockquote':
        return _prefixed(_block(element, depth), '> ');
      case 'ul' || 'ol':
        return _list(element, depth);
      case 'table':
        return _table(element, depth);
      case 'a':
        return withAddress(_block(element, depth), _links.addressOf(element));
      default:
        return _block(element, depth);
    }
  }

  static String _prefixed(String text, String prefix) =>
      text.split('\n').map((line) => '$prefix$line'.trimRight()).join('\n');

  String _list(Element list, int depth) {
    final out = <String>[];
    var number = int.tryParse(list.attributes['start'] ?? '') ?? 1;
    for (final item in list.children) {
      final text = item.localName == 'li'
          ? _block(item, depth + 1)
          : _blockElement(item, depth + 1);
      if (text.trim().isEmpty) continue;
      final marker = list.localName == 'ol' ? '${number++}. ' : '- ';
      final lines = text
          .replaceAll(RegExp(r'(?<!\n)\n{2,}(?=[ \t]*(?:-|\d{1,9}\.) )'), '\n')
          .split('\n');
      out.add(
        [
          '$marker${lines.first}',
          for (final line in lines.skip(1))
            line.isEmpty ? '' : '${' ' * marker.length}$line',
        ].join('\n'),
      );
    }
    return out.join('\n');
  }

  String _table(Element table, int depth) {
    final rows = [
      for (final row in table.querySelectorAll('tr'))
        // Rows of a table inside a cell belong to that table.
        if (_tableOf(row) == table)
          [
            for (final cell in row.children)
              if (cell.localName == 'td' || cell.localName == 'th')
                flat(_inlineChildren(cell, depth + 1)).replaceAll('|', r'\|'),
          ],
    ].where((row) => row.any((cell) => cell.isNotEmpty)).toList();
    if (rows.isEmpty) return '';
    final width = rows.map((row) => row.length).reduce((a, b) => a > b ? a : b);
    // Tables with one column are only used for layout.
    if (width < 2) return rows.map((row) => row.join()).join('\n\n');
    String line(List<String> cells) {
      final missing = width > _maxFilledColumns ? 0 : width - cells.length;
      return '| ${[...cells, for (var i = 0; i < missing; i++) ''].join(' | ')} |';
    }

    return [
      line(rows.first),
      '|${' --- |' * width}',
      ...rows.skip(1).map(line),
    ].join('\n');
  }

  static Element? _tableOf(Element row) {
    var parent = row.parent;
    while (parent != null && parent.localName != 'table') {
      parent = parent.parent;
    }
    return parent;
  }

  String _inlineChildren(Element element, int depth) =>
      [for (final node in element.nodes) _inline(node, depth + 1)].join();

  String _inline(Node node, int depth) {
    if (depth > maxPageDepth) return '';
    if (node is Text) return node.data.replaceAll(RegExp(r'\s+'), ' ');
    if (node is! Element) return '';
    switch (node.localName) {
      case 'br':
        return '\n';
      case 'img':
        final alt = flat(node.attributes['alt'] ?? '');
        return alt.isEmpty ? '' : '[IMAGE: $alt]';
      case 'code' || 'kbd' || 'samp':
        final code = flat(node.text);
        return code.isEmpty ? '' : '`$code`';
      case 'strong' || 'b':
        return _marked(_inlineChildren(node, depth), '**');
      case 'em' || 'i':
        return _marked(_inlineChildren(node, depth), '*');
      case 'a':
        final text = flat(_inlineChildren(node, depth));
        final url = _links.addressOf(node);
        if (text.isEmpty) return '';
        return url == null || url == text ? text : '[$text]($url)';
      default:
        final text = _inlineChildren(node, depth);
        // What stands below each other is not one word.
        return _blocks.contains(node.localName) ? ' $text ' : text;
    }
  }

  static String _marked(String text, String mark) {
    final inner = text.trim();
    if (inner.isEmpty) return text;
    final before = text.startsWith(RegExp(r'\s')) ? ' ' : '';
    final after = text.endsWith(' ') ? ' ' : '';
    return '$before$mark$inner$mark$after';
  }
}
