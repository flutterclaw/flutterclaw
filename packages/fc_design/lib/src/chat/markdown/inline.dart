import 'package:flutter/widgets.dart';
import 'package:markdown/markdown.dart' as md;

import '../../foundation/theme.dart';
import '../../foundation/whole_characters.dart';
import 'address.dart';
import 'heal.dart';
import 'math.dart';
import 'parser.dart';

/// A link inside of a paragraph, with the words that stand for it.
typedef InlineLink = ({Uri address, String text, TextRange range});

/// What [buildInline] made: the text, and where in it things are that the
/// paragraph draws or handles itself.
final class InlineContent {
  const InlineContent({
    required this.span,
    required this.links,
    required this.codes,
    required this.blocks,
  });

  final TextSpan span;
  final List<InlineLink> links;

  /// Ranges that get a rounded background.
  final List<TextRange> codes;

  /// Pictures and large formulas, which stand below the text.
  final List<md.Element> blocks;
}

/// The colors and weights of inline text, resolved once per paragraph.
@immutable
final class InlineStyles {
  const InlineStyles({
    required this.base,
    required this.link,
    required this.code,
    required this.strong,
    required this.slanted,
  });

  factory InlineStyles.of(BuildContext context, TextStyle base) {
    final fc = context.fc;
    final code = fc.type.code;
    return InlineStyles(
      base: base,
      link: TextStyle(
        color: AgentTint.of(context).solid,
        decoration: TextDecoration.underline,
        decorationColor: AgentTint.of(context).solid.withValues(alpha: 0.35),
      ),
      // The monospaced face is wider, so it is set a little smaller than the
      // text around it.
      code: TextStyle(
        fontFamily: code.fontFamily,
        fontFamilyFallback: code.fontFamilyFallback,
        fontSize: base.fontSize! * 0.88,
        letterSpacing: 0,
      ),
      strong: fc.isApple ? FontWeight.w600 : FontWeight.w700,
      slanted: fc.type.slanted,
    );
  }

  final TextStyle base;
  final TextStyle link;
  final TextStyle code;
  final FontWeight strong;

  /// Makes the italics of a style.
  final TextStyle Function(TextStyle style) slanted;
}

/// Turns what the parser found into text.
///
/// [linkSpan] makes the text of a link that knows what to do on a tap. Between words
/// that are written from right to left, code keeps the order of its own characters.
InlineContent buildInline(
  List<md.Node> nodes,
  InlineStyles styles, {
  required bool isRightToLeft,
  required InlineSpan Function(
    int index,
    Uri address,
    List<InlineSpan> children,
  )
  linkSpan,
}) {
  final builder = _InlineBuilder(styles, linkSpan, isRightToLeft);
  final children = builder.build(nodes, styles.base);
  return InlineContent(
    span: TextSpan(style: styles.base, children: children),
    links: builder.links,
    codes: builder.codes,
    blocks: builder.blocks,
  );
}

final class _InlineBuilder {
  _InlineBuilder(this.styles, this.linkSpan, this.isRightToLeft);

  final InlineStyles styles;
  final InlineSpan Function(int, Uri, List<InlineSpan>) linkSpan;
  final bool isRightToLeft;
  final links = <InlineLink>[];
  final codes = <TextRange>[];
  final blocks = <md.Element>[];
  var _offset = 0;

  List<InlineSpan> build(List<md.Node> nodes, TextStyle style) {
    final spans = <InlineSpan>[];
    // HTML tags change the style until they are closed.
    final open = <({String name, TextStyle before})>[];
    var current = style;
    for (var node in nodes) {
      if (open.lastOrNull?.name case final name?
          when node is md.Text && (name == 'sup' || name == 'sub')) {
        node = md.Element.text(name, node.text);
      }
      if (node is md.Element && node.tag == MarkdownTag.html) {
        final name = node.attributes['name']!;
        if (!node.attributes.containsKey('close')) {
          open.add((name: name, before: current));
          current = _styleOf(name, current) ?? current;
        } else {
          final index = open.lastIndexWhere((tag) => tag.name == name);
          if (index >= 0) {
            current = open[index].before;
            open.removeRange(index, open.length);
          }
        }
        continue;
      }
      final span = _node(node, current);
      if (span != null) spans.add(span);
    }
    return spans;
  }

  InlineSpan? _node(md.Node node, TextStyle style) {
    if (node is! md.Element) return _text(drawable(node.textContent), style);
    final children = node.children ?? const <md.Node>[];
    switch (node.tag) {
      case 'br':
        return _text('\n', style);
      case 'code':
        return _code(drawable(node.textContent), _codeStyle(style));
      case 'a':
        return _link(node, children, style);
      case 'img':
        blocks.add(node);
        return null;
      case MarkdownTag.mathBlock:
        blocks.add(node);
        return null;
      case MarkdownTag.math:
        _offset++;
        return formulaSpan(node.textContent, style);
      case 'input':
        return null;
      case 'sup' || 'sub':
        final characters = _raised(node, style);
        if (characters != null) return characters;
        final inner = _styleOf(node.tag, style)!;
        return TextSpan(style: inner, children: build(children, inner));
      default:
        final inner = _styleOf(node.tag, style) ?? style;
        return TextSpan(style: inner, children: build(children, inner));
    }
  }

  InlineSpan _code(String text, TextStyle style) {
    // Without these marks the slash of `/model` would stand behind it.
    final (open, close) = isRightToLeft ? ('\u2066', '\u2069') : ('', '');
    final start = _offset + open.length;
    codes.add(TextRange(start: start, end: start + text.length));
    _offset = start + text.length + close.length;
    return TextSpan(
      text: '$open$text$close',
      semanticsLabel: isRightToLeft ? text : null,
      style: style,
    );
  }

  InlineSpan _link(md.Element node, List<md.Node> children, TextStyle style) {
    final inner = style.merge(styles.link);
    final start = _offset;
    final address = switch (node.attributes['href']) {
      null || '' || pendingLink => null,
      final href => addressOf(href),
    };
    final spans = build(children, inner);
    if (address == null) return TextSpan(style: inner, children: spans);
    links.add((
      address: address,
      text: node.textContent,
      range: TextRange(start: start, end: _offset),
    ));
    return linkSpan(links.length - 1, address, spans);
  }

  /// Small raised and lowered letters. Many fonts have no such feature, but nearly
  /// all have the characters.
  InlineSpan? _raised(md.Element node, TextStyle style) {
    final small = node.tag == 'sup' ? _superscripts : _subscripts;
    final text = node.textContent;
    if (text.split('').every(small.containsKey)) {
      return _text(text.split('').map((char) => small[char]).join(), style);
    }
    return null;
  }

  static const _superscripts = {
    '0': '⁰', '1': '¹', '2': '²', '3': '³', '4': '⁴', //
    '5': '⁵', '6': '⁶', '7': '⁷', '8': '⁸', '9': '⁹',
    '+': '⁺', '-': '⁻', '=': '⁼', '(': '⁽', ')': '⁾', 'n': 'ⁿ', 'i': 'ⁱ',
  };
  static const _subscripts = {
    '0': '₀', '1': '₁', '2': '₂', '3': '₃', '4': '₄', //
    '5': '₅', '6': '₆', '7': '₇', '8': '₈', '9': '₉',
    '+': '₊', '-': '₋', '=': '₌', '(': '₍', ')': '₎',
  };

  TextSpan _text(String text, TextStyle style) {
    _offset += text.length;
    return TextSpan(text: text, style: style);
  }

  TextStyle _codeStyle(TextStyle style) => style.merge(
    // Code inside of a heading grows with it.
    styles.code.copyWith(
      fontSize: styles.code.fontSize! * style.fontSize! / styles.base.fontSize!,
    ),
  );

  TextStyle? _styleOf(String tag, TextStyle style) => switch (tag) {
    'strong' || 'b' => style.copyWith(fontWeight: styles.strong),
    'em' || 'i' => styles.slanted(style),
    'del' || 's' => style.copyWith(decoration: TextDecoration.lineThrough),
    'u' || 'ins' => style.copyWith(decoration: TextDecoration.underline),
    'sup' => style.copyWith(fontFeatures: const [FontFeature.superscripts()]),
    'sub' => style.copyWith(fontFeatures: const [FontFeature.subscripts()]),
    'code' || 'kbd' => _codeStyle(style),
    'small' => style.copyWith(fontSize: style.fontSize! * 0.88),
    'mark' => style.copyWith(
      backgroundColor: styles.link.color?.withValues(alpha: 0.15),
    ),
    _ => null,
  };
}
