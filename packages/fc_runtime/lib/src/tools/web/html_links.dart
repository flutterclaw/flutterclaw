import 'package:html/dom.dart';

import '../text_window.dart';
import 'html_noise.dart';

/// Text on one line.
String flat(String text) => text.replaceAll(RegExp(r'\s+'), ' ').trim();

/// The addresses of the links in a page or a letter.
///
/// Lists of news and products link to each address several times: around the
/// picture, at the heading and under "Read more". In a page only one of these
/// links keeps the address, because what an agent can read at once is limited.
final class PageLinks {
  /// A letter keeps every address the way it was written.
  PageLinks.ofLetter(this._base) : _keepers = null;

  /// Also gives words to links in [main] that have none.
  PageLinks.ofPage(Element main, this._base) : _keepers = {} {
    _search(main, 0, null);
    _giveWords();
  }

  final Uri _base;

  /// The link that keeps the address, for every address of a page.
  final Map<String, Element>? _keepers;

  /// Addresses whose keeper stands at no heading, which would be the best place.
  final Set<String> _besideHeadings = {};

  /// Empty links and pictures, for addresses without a better one.
  final List<Element> _wordless = [];
  final Map<Element, _Headings> _headings = {};

  /// The absolute address of [link]. Null when it leads nowhere useful or when
  /// another link of the page shows it.
  String? addressOf(Element link) {
    final url = _resolve(link);
    final keepers = _keepers;
    return keepers == null || keepers[url] == link ? url : null;
  }

  String? _resolve(Element link) {
    final text = link.attributes['href']?.trim() ?? '';
    if (text.isEmpty || text.startsWith('#')) return null;
    final relative = Uri.tryParse(text);
    if (relative == null) return null;
    final url = _base.resolveUri(relative);
    if (!url.isScheme('http') && !url.isScheme('https')) return null;
    final address = url.toString().replaceAll(')', '%29');
    return _keepers == null ? address : _withoutTracking(address);
  }

  /// Notes links and headings in one walk, because pages can have very many.
  _Headings _search(Element element, int depth, _Heading? inside) {
    final found = _Headings();
    for (final child in element.children) {
      // Of code only the text is written.
      if (depth > maxPageDepth || _code.contains(child.localName)) continue;
      final heading = _headingNames.contains(child.localName)
          ? _Heading(child)
          : null;
      final inner = _search(child, depth + 1, heading ?? inside);
      if (child.localName == 'a') _note(child, inside ?? inner.first);
      if (heading != null) found.add(heading);
      found.addAll(inner);
    }
    return _headings[element] = found;
  }

  /// [heading] stands around [link] or in it.
  void _note(Element link, _Heading? heading) {
    final url = _resolve(link);
    if (url == null) return;
    if (flat(link.text).isEmpty) {
      // An empty link to a part of this page only marks a place.
      if (_withoutPart(url) != _withoutPart('$_base')) _wordless.add(link);
      return;
    }
    heading?.hasLink = true;
    final isFirst = !_keepers!.containsKey(url);
    final isBetter = heading != null && _besideHeadings.remove(url);
    if (isFirst && heading == null) _besideHeadings.add(url);
    if (isFirst || isBetter) _keepers[url] = link;
  }

  static String _withoutPart(String address) => address.split('#').first;

  void _giveWords() {
    final keepers = _keepers!;
    for (final link in _wordless) {
      final url = _resolve(link)!;
      if (keepers.containsKey(url)) continue;
      if (link.querySelector('img[alt]:not([alt=""])') != null) {
        keepers[url] = link;
        continue;
      }
      // What a screen reader says for it. Often an empty link lies over a card
      // and repeats its heading.
      final label = flat(
        link.attributes['aria-label'] ?? link.attributes['title'] ?? '',
      );
      if (label.isEmpty) continue;
      final heading = _headingOf(link);
      if (heading != null && heading.isCalled(label)) {
        keepers[url] = heading.linkTo(link.attributes['href']!);
      } else {
        link.text = safeHead(label, _maxLabel);
        keepers[url] = link;
      }
    }
  }

  /// The only heading of the card that [link] lies over.
  _Heading? _headingOf(Element link) {
    var card = link.parent;
    for (var up = 0; up < 3 && card != null; up++) {
      final headings = _headings[card];
      if (headings == null || headings.areSeveral) return null;
      if (headings.first case final heading?) return heading;
      card = card.parent;
    }
    return null;
  }

  static const int _maxLabel = 200;
  static const Set<String> _code = {'pre', 'code', 'kbd', 'samp'};
  static const Set<String> _headingNames = {'h1', 'h2', 'h3', 'h4', 'h5', 'h6'};
}

final class _Headings {
  _Heading? first;
  bool areSeveral = false;

  void add(_Heading heading) {
    areSeveral |= first != null;
    first ??= heading;
  }

  void addAll(_Headings others) {
    if (others.first case final heading?) add(heading);
    areSeveral |= others.areSeveral;
  }
}

final class _Heading {
  _Heading(this._element);

  final Element _element;
  bool hasLink = false;
  late final String _words = _wordsOf(_element.text);

  /// Whether [label] says the same, perhaps without the topic that stands in
  /// front. The title of the page itself leads nowhere.
  bool isCalled(String label) {
    if (hasLink || _element.localName == 'h1') return false;
    final words = _wordsOf(label);
    return 2 * words.length > _words.length && _words.endsWith(words);
  }

  Element linkTo(String href) {
    hasLink = true;
    final link = Element.tag('a')..attributes['href'] = href;
    _element.reparentChildren(link);
    _element.append(link);
    return link;
  }

  static String _wordsOf(String text) => text
      .toLowerCase()
      .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
      .trim();
}

/// [address] without what only tells a site where its visitors come from.
String _withoutTracking(String address) {
  final start = address.indexOf('?');
  if (start < 0) return address;
  final hash = address.indexOf('#', start);
  final end = hash < 0 ? address.length : hash;
  final parts = address.substring(start + 1, end).split('&');
  final kept = parts.where((part) => !_tracking.hasMatch(part)).toList();
  if (kept.length == parts.length) return address;
  return '${address.substring(0, start)}'
      '${kept.isEmpty ? '' : '?${kept.join('&')}'}${address.substring(end)}';
}

final RegExp _tracking = RegExp(
  '^(?:utm_[a-z_]+|at_(?:medium|campaign)|fbclid|gclid|dclid|gbraid|wbraid|'
  'msclkid|yclid|igshid|srsltid|mc_cid|mc_eid|_hsenc|_hsmi)(?:=|\$)',
  caseSensitive: false,
);

/// [text], the blocks that stand in one link, with the address of that link.
/// Markdown has no link around blocks, so their heading gets it, or the first
/// line with words.
String withAddress(String text, String? url) {
  if (url == null || text.isEmpty) return text;
  final lines = text.split('\n');
  var isInCode = false;
  int? heading;
  int? words;
  for (final (index, line) in lines.indexed) {
    if (line.trimLeft().startsWith('```')) isInCode = !isInCode;
    if (isInCode) continue;
    if (_headingLine.hasMatch(line)) {
      heading = index;
      break;
    }
    if (_plainLine.hasMatch(line)) words ??= index;
  }
  final at = heading ?? words;
  if (at == null) {
    return lines.length == 1 && !text.startsWith('|')
        ? '[$text]($url)'
        : '$text\n\n$url';
  }
  final marks = _marks.matchAsPrefix(lines[at])![0]!;
  lines[at] = '$marks[${lines[at].substring(marks.length)}]($url)';
  return lines.join('\n');
}

final RegExp _marks = RegExp(r'\s*(?:(?:#{1,6}|-|>|\d{1,9}\.) +)*');
final RegExp _headingLine = RegExp(r'^[\s>-]*#{1,6} ');
final RegExp _plainLine = RegExp(
  r'^(?!\s*(?:\[IMAGE:|\||```)).*[\p{L}\p{N}]',
  unicode: true,
);
