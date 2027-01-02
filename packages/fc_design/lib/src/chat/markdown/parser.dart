import 'package:markdown/markdown.dart' as md;

import 'address.dart';
import 'blocks.dart';
import 'emphasis.dart';
import 'heal.dart';

/// Elements that only we make, next to those of HTML.
abstract final class MarkdownTag {
  /// A formula; the source is in the text.
  static const math = 'fc-math';

  /// A formula on its own line that was written inside of a paragraph.
  static const mathBlock = 'fc-math-block';

  /// An HTML tag that changes how the text after it looks. `name` and `close`
  /// are in the attributes.
  static const html = 'fc-html';
}

/// A block and what the parser made of it.
final class ParsedBlock {
  const ParsedBlock(this.block, this.nodes);

  final MarkdownBlock block;

  /// Empty for code and formulas, whose source is all there is.
  final List<md.Node> nodes;
}

/// A Markdown text that may still grow.
///
/// Every block is parsed when it is complete and never again, except when a link
/// definition arrives that it was waiting for. Only the open end is parsed on
/// every change.
final class MarkdownDocument {
  var _splitter = MarkdownSplitter();
  var _text = '';
  var _parsed = <ParsedBlock>[];
  var _tail = const <ParsedBlock>[];
  var _finished = false;
  final _references = <String, md.LinkReference>{};

  /// How many blocks went through the parser, for tests.
  int get parses => _parses;
  var _parses = 0;

  /// Blocks that do not change any more. A new list if one of the old ones did.
  List<ParsedBlock> get closed => _parsed;

  /// The end that may still change. The last one is open.
  List<ParsedBlock> get tail => _tail;

  /// Whether no more text will follow.
  bool get isFinished => _finished;

  /// The pictures from the web in the text, once it is finished.
  Set<Uri> webPictures = const {};

  /// Shows [text]. Cheap if it only grew.
  void update(String text, {required bool streaming}) {
    if (_finished || !text.startsWith(_text)) {
      if (_finished && !streaming && text == _text) return;
      _reset();
    }
    if (text.length == _text.length && streaming && _tail.isNotEmpty) return;
    _splitter.add(text.substring(_text.length));
    _text = text;
    if (!streaming) {
      _splitter.finish();
    }
    for (var i = _parsed.length; i < _splitter.closed.length; i++) {
      _parsed.add(_parse(_splitter.closed[i]));
    }
    _tail = streaming ? _parseTail() : const [];
    if (!streaming) {
      _finished = true;
      _joinPictures();
      webPictures = {
        for (final parsed in _parsed) ..._webPicturesIn(parsed.nodes),
      };
    }
  }

  /// Makes one paragraph of those that have nothing but pictures and follow each
  /// other, so that they are shown together.
  void _joinPictures() {
    final joined = <ParsedBlock>[];
    var last = const <md.Node>[];
    for (final parsed in _parsed) {
      final pictures = _picturesOf(parsed);
      if (pictures.isNotEmpty && last.isNotEmpty) {
        last = [...last, ...pictures];
        joined.last = ParsedBlock(joined.last.block, [md.Element('p', last)]);
      } else {
        joined.add(parsed);
        last = pictures;
      }
    }
    if (joined.length < _parsed.length) _parsed = joined;
  }

  static List<md.Node> _picturesOf(ParsedBlock parsed) =>
      switch (parsed.nodes) {
        [md.Element(tag: 'p', children: final inside?)]
            when inside.any((node) => webPictureAddress(node) != null) &&
                inside.every(
                  (node) =>
                      webPictureAddress(node) != null ||
                      node.textContent.trim().isEmpty,
                ) =>
          [
            for (final node in inside)
              if (webPictureAddress(node) != null) node,
          ],
        _ => const [],
      };

  static Iterable<Uri> _webPicturesIn(List<md.Node> nodes) sync* {
    for (final node in nodes) {
      if (webPictureAddress(node) case final address?) yield address;
      if (node case md.Element(:final children?)) {
        yield* _webPicturesIn(children);
      }
    }
  }

  void _reset() {
    _splitter = MarkdownSplitter();
    _text = '';
    _parsed = [];
    _tail = const [];
    _finished = false;
    webPictures = const {};
    _references.clear();
  }

  List<ParsedBlock> _parseTail() {
    final blocks = _splitter.tail();
    return [
      for (final (index, block) in blocks.indexed)
        // Most of the time only the last one is new.
        if (index < _tail.length && _tail[index].block == block)
          _tail[index]
        else
          _parse(block),
    ];
  }

  ParsedBlock _parse(MarkdownBlock block) {
    if (block.kind == MarkdownBlockKind.code ||
        block.kind == MarkdownBlockKind.math) {
      return ParsedBlock(block, const []);
    }
    _parses++;
    final document = md.Document(extensionSet: _syntaxes, encodeHtml: false);
    document.linkReferences.addAll(_references);
    final nodes = document.parse(
      block.closed ? block.source : healMarkdown(block.source),
    );
    if (block.closed && document.linkReferences.length > _references.length) {
      _addReferences(document.linkReferences);
    }
    return ParsedBlock(block, nodes);
  }

  void _addReferences(Map<String, md.LinkReference> found) {
    final labels = [
      for (final label in found.keys)
        if (!_references.containsKey(label)) '[$label]',
    ];
    _references.addAll(found);
    for (final (index, parsed) in _parsed.indexed) {
      final source = parsed.block.source.toLowerCase();
      if (labels.any(source.contains)) {
        _parsed = [..._parsed]..[index] = _parse(parsed.block);
      }
    }
  }

  static final _syntaxes = md.ExtensionSet(
    const [
      md.FencedCodeBlockSyntax(),
      md.TableSyntax(),
      md.SetextHeaderSyntax(),
      md.UnorderedListWithCheckboxSyntax(),
      md.OrderedListWithCheckboxSyntax(),
      md.AlertBlockSyntax(),
    ],
    [
      _MathSyntax(),
      _NoteSyntax(),
      _HtmlSyntax(),
      LooseEmphasisSyntax.asterisk(),
      LooseEmphasisSyntax.tilde(),
      md.StrikethroughSyntax(),
      md.AutolinkExtensionSyntax(),
    ],
  );
}

/// `$x$`, `$$x$$`, `\(x\)` and `\[x\]` inside of a paragraph.
final class _MathSyntax extends md.InlineSyntax {
  _MathSyntax()
    : super(
        r'\$\$((?:[^$\\]|\\[^])+?)\$\$'
        r'|\$(?![\s$])((?:[^$\\\n]|\\.)*?(?:[^\s$\\]|\\.))\$(?!\d)'
        r'|\\\(([^]+?)\\\)'
        r'|\\\[([^]+?)\\\]',
      );

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final block = match[1] ?? match[4];
    parser.addNode(
      block != null
          ? md.Element.text(MarkdownTag.mathBlock, block.trim())
          : md.Element.text(MarkdownTag.math, (match[2] ?? match[3])!.trim()),
    );
    return true;
  }
}

/// The number of a footnote, in the text and in front of the note itself.
final class _NoteSyntax extends md.InlineSyntax {
  _NoteSyntax()
    : super(r'\[\^([^\]\s]{1,20})\](:[ \t]*)?', startCharacter: 0x5B);

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    parser.addNode(md.Element.text('sup', match[1]!));
    if (match[2] != null) parser.addNode(md.Text(' '));
    return true;
  }
}

/// The few HTML tags that models use inside of text. All others stay visible,
/// because they are more often the subject than markup.
final class _HtmlSyntax extends md.InlineSyntax {
  _HtmlSyntax()
    : super(
        r'<(/?)(br|b|strong|i|em|u|ins|s|del|sub|sup|kbd|code|mark|small|span|'
        r'summary|details)(?:\s[^<>]*)?/?>|<!--[^]*?-->',
        startCharacter: 0x3C,
        caseSensitive: false,
      );

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final name = match[2]?.toLowerCase();
    if (name == null) return true;
    parser.addNode(
      name == 'br'
          ? md.Element.empty('br')
          : md.Element.empty(MarkdownTag.html, {
              'name': name,
              if (match[1]!.isNotEmpty) 'close': '',
            }),
    );
    return true;
  }
}
