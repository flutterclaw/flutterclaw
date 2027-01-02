import 'package:html/dom.dart';

/// Elements deeper than this are dropped. Real pages stay far below, and the
/// functions that read a page call themselves for every level.
const int maxPageDepth = 200;

/// The characters of a page before anything was taken out, without spaces and
/// without what scripts and styles say.
typedef PageSizes = ({
  /// What a visitor could see, menus and forms included.
  int shown,

  /// What a style hides, often only until the scripts of the page run.
  int hidden,
});

const Set<String> _noise = {
  'script', 'style', 'noscript', 'template', 'svg', 'canvas', 'iframe', //
  'object', 'embed', 'select', 'textarea', 'input', 'dialog', 'link', 'meta',
  'audio', 'video', ..._pageParts,
};

/// What belongs to a page and not to a letter.
const Set<String> _pageParts = {'nav', 'footer', 'aside', 'form', 'button'};

final RegExp _hiddenStyle = RegExp(
  r'display\s*:\s*none|visibility\s*:\s*hidden|font-size\s*:\s*0(?![.\d]*[1-9])'
  r'|opacity\s*:\s*0(?![.\d]*[1-9])',
  caseSensitive: false,
);

RegExp _named(String words) =>
    RegExp('(?:^|[\\s_-])(?:$words)(?:\$|[\\s_-])', caseSensitive: false);

final RegExp _noiseName = _named(
  'cookie|consent|newsletter|breadcrumb|sidebar|advert|promo|related|'
  'share|social|comments?',
);
final RegExp _cookieName = _named('cookie|consent');
final RegExp _shareName = _named('share|social');
final RegExp _commentName = _named('comments?');

/// Boxes that often hold other articles, or comments marked up like articles.
final RegExp _listName = _named('newsletter|advert|promo|related|comments?');

/// Takes out of [root] what is no content. A page loses its menus and boxes, a
/// letter only what its reader does not see.
PageSizes removeNoise(Element root, {required bool isLetter}) {
  final sizes = isLetter ? null : _Sizes(root);
  var hidden = 0;
  final doomed = <Element>[];
  final open = [(root, 0)];
  while (open.isNotEmpty) {
    final (element, depth) = open.removeLast();
    for (final child in element.children) {
      if (depth > maxPageDepth ||
          (sizes == null
              ? _noise.contains(child.localName) &&
                    !_pageParts.contains(child.localName)
              : sizes.isDecoration(child))) {
        doomed.add(child);
      } else if (_isHidden(child)) {
        doomed.add(child);
        if (sizes != null) hidden += _sizeOf(child, depth + 1);
      } else {
        open.add((child, depth + 1));
      }
    }
  }
  for (final element in doomed) {
    element.remove();
  }
  return (shown: sizes?.total ?? 0, hidden: hidden);
}

bool _isHidden(Element element) {
  final attributes = element.attributes;
  return attributes.containsKey('hidden') ||
      attributes['aria-hidden'] == 'true' ||
      _hiddenStyle.hasMatch(attributes['style'] ?? '');
}

String _namesOf(Element element) =>
    '${element.attributes['class'] ?? ''} ${element.attributes['id'] ?? ''}';

bool _hasNoWords(Element element) =>
    _noise.contains(element.localName) &&
    !_pageParts.contains(element.localName);

final RegExp _blank = RegExp(r'\s+');

int _sizeOf(Node node, int depth) {
  if (node is Text) return node.data.replaceAll(_blank, '').length;
  if (node is! Element || depth > maxPageDepth || _hasNoWords(node)) return 0;
  return node.nodes.fold(0, (sum, child) => sum + _sizeOf(child, depth + 1));
}

/// How much text stands in an element, and how much of it in links and buttons.
typedef _Size = ({int all, int linked, bool hasTitle, bool hasArticle});

/// Where the text of a page stands. A name or a form alone does not say that an
/// element is decoration: many sites keep everything in one form, or call the
/// box around the article after the sidebar in it.
final class _Sizes {
  _Sizes(Element root) {
    final page = _measure(root, 0, inComments: false);
    total = page.all;
    // Menus are no reason to take a short talk for an article.
    _isTalk = 2 * _commented > page.all - page.linked;
  }

  late final int total;
  late final bool _isTalk;

  /// Without links, in all comments.
  int _commented = 0;
  final Map<Element, _Size> _of = {};

  _Size _measure(Element element, int depth, {required bool inComments}) {
    if (depth > maxPageDepth || _hasNoWords(element) || _isHidden(element)) {
      return (all: 0, linked: 0, hasTitle: false, hasArticle: false);
    }
    final isComment = !inComments && _commentName.hasMatch(_namesOf(element));
    var all = 0;
    var linked = 0;
    var hasTitle = const {'main', 'h1'}.contains(element.localName);
    var hasArticle = element.localName == 'article';
    for (final node in element.nodes) {
      if (node is Text) {
        all += node.data.replaceAll(_blank, '').length;
      } else if (node is Element) {
        final inner = _measure(
          node,
          depth + 1,
          inComments: inComments || isComment,
        );
        all += inner.all;
        linked += inner.linked;
        hasTitle |= inner.hasTitle;
        hasArticle |= inner.hasArticle;
      }
    }
    if (const {'a', 'button'}.contains(element.localName)) linked = all;
    if (isComment) _commented += all - linked;
    return _of[element] = (
      all: all,
      linked: linked,
      hasTitle: hasTitle,
      hasArticle: hasArticle,
    );
  }

  bool isDecoration(Element element) {
    final name = element.localName;
    final isForm = name == 'form';
    if (_noise.contains(name) && !isForm) return true;
    if (const {'article', 'main', 'body'}.contains(name)) return false;
    final names = _namesOf(element);
    if (!isForm && !_noiseName.hasMatch(names)) return false;
    final size = _of[element];
    // Hidden, or too deep.
    if (size == null) return true;
    if (size.hasTitle) return false;
    if (size.hasArticle && !_listName.hasMatch(names)) return false;
    if (_cookieName.hasMatch(names)) return true;
    if (2 * size.all > total) return false;
    if (isForm) return true;
    // On a page of a forum the comments are what people come for.
    if (_isTalk && _commentName.hasMatch(names)) return false;
    // Buttons to share a page have hardly any words that are not links.
    return !_shareName.hasMatch(names) || size.all - size.linked < _fewWords;
  }

  static const int _fewWords = 25;
}
