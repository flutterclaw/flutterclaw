import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:markdown/markdown.dart' as md;

import '../../controls/focus_mark.dart';
import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import '../strings.dart';
import 'address.dart';
import 'direction.dart';
import 'inline.dart';
import 'links.dart';

/// One paragraph: text with links that can be tapped, held and reached with the
/// keyboard, and inline code on rounded ground.
class MarkdownText extends StatefulWidget {
  const MarkdownText(
    this.nodes, {
    required this.style,
    this.align = TextAlign.start,
    this.blockBuilder,
    super.key,
  });

  final List<md.Node> nodes;
  final TextStyle style;
  final TextAlign align;

  /// Shows a picture or a large formula that was written inside of the text.
  /// They stand below it, pictures from the web that follow each other together.
  final Widget Function(List<md.Element> elements)? blockBuilder;

  @override
  State<MarkdownText> createState() => _MarkdownTextState();
}

class _MarkdownTextState extends State<MarkdownText> {
  final _recognizers = <LinkRecognizer>[];
  late InlineContent _content;
  late TextDirection _direction;
  int? _focused;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _build();
  }

  @override
  void didUpdateWidget(MarkdownText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.nodes != widget.nodes || oldWidget.style != widget.style) {
      _build();
    }
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  void _build() {
    _disposeRecognizers();
    final styles = InlineStyles.of(context, widget.style);
    _direction = directionOfNodes(widget.nodes, Directionality.of(context));
    _content = buildInline(
      widget.nodes,
      styles,
      isRightToLeft: _direction == TextDirection.rtl,
      linkSpan: (index, address, children) {
        final recognizer = LinkRecognizer(
          onOpen: () => _open(index),
          onMenu: () => unawaited(showLinkMenu(context, address)),
        );
        _recognizers.add(recognizer);
        return TextSpan(
          style: index == _focused
              ? styles.link.copyWith(
                  backgroundColor: styles.link.color?.withValues(alpha: 0.18),
                )
              : styles.link,
          recognizer: recognizer,
          mouseCursor: SystemMouseCursors.click,
          children: [
            // Recognizers are not inherited by the spans inside.
            for (final child in children)
              child is TextSpan && child.children == null
                  ? TextSpan(
                      text: child.text,
                      semanticsLabel: child.semanticsLabel,
                      style: child.style,
                      recognizer: recognizer,
                      mouseCursor: SystemMouseCursors.click,
                    )
                  : child,
          ],
        );
      },
    );
    if (_focused case final index? when index >= _content.links.length) {
      _focused = null;
    }
  }

  void _open(int index) {
    final link = _content.links[index];
    unawaited(openLink(context, link.address, link.text));
  }

  KeyEventResult _onKey(int index, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final address = _content.links[index].address;
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter) {
      _open(index);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.contextMenu ||
        event.logicalKey == LogicalKeyboardKey.f10 &&
            HardwareKeyboard.instance.isShiftPressed) {
      unawaited(showLinkMenu(context, address));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _onFocus(int index, {required bool focused}) => setState(() {
    if (focused) {
      _focused = index;
    } else if (_focused == index) {
      _focused = null;
    }
    _build();
  });

  /// Of the link that has the focus, one for each line it is in.
  List<Rect> _placesOfFocus(RenderBox box) {
    RenderObject? inner = box;
    while (inner != null && inner is! RenderParagraph) {
      RenderObject? child;
      inner.visitChildren((one) => child = one);
      inner = child;
    }
    final index = _focused;
    if (inner is! RenderParagraph || index == null) return const [];
    final range = _content.links[index].range;
    final lines = <Rect>[];
    for (final part in inner.getBoxesForSelection(
      TextSelection(baseOffset: range.start, extentOffset: range.end),
    )) {
      final rect = part.toRect();
      // Bold words in a link are a part of their own.
      if (lines.isNotEmpty &&
          rect.center.dy > lines.last.top &&
          rect.center.dy < lines.last.bottom) {
        lines.last = lines.last.expandToInclude(rect);
      } else {
        lines.add(rect);
      }
    }
    return lines;
  }

  @override
  Widget build(BuildContext context) {
    final content = _content;
    final colors = context.colors;
    Widget text = RichText(
      text: content.span,
      textAlign: widget.align,
      textDirection: _direction,
      textScaler: MediaQuery.textScalerOf(context),
      selectionRegistrar: SelectionContainer.maybeOf(context),
      selectionColor: AgentTint.of(context).solid.withValues(alpha: 0.25),
    );
    if (content.codes.isNotEmpty) {
      text = _CodeGround(
        ranges: content.codes,
        color: colors.text.withValues(alpha: colors.isDark ? 0.14 : 0.07),
        radius: 5,
        child: text,
      );
    }
    if (content.links.isNotEmpty) {
      final words = context.chatStrings;
      final isAlone = content.links.length == 1;
      text = Semantics(
        // The actions are at a node of their own, which needs a name.
        label: isAlone ? null : words.copyLink,
        customSemanticsActions: {
          for (final link in content.links)
            CustomSemanticsAction(
              label: '${words.copyLink}: ${linkLabel(link.address)}',
            ): () => unawaited(
              Clipboard.setData(ClipboardData(text: '${link.address}')),
            ),
        },
        child: text,
      );
      // With one link a tap can only mean that one, so nobody has to go through
      // the text piece by piece.
      if (isAlone) text = MergeSemantics(child: text);
      // One node per link around the same text: the keyboard reaches them in the
      // order of the text, and nothing is laid out differently.
      for (var i = content.links.length - 1; i >= 0; i--) {
        text = Focus(
          includeSemantics: false,
          onFocusChange: (focused) => _onFocus(i, focused: focused),
          onKeyEvent: (_, event) => _onKey(i, event),
          child: text,
        );
      }
      text = FocusMark(
        shape: context.fc.shape.rounded(FcSpace.x1),
        gap: 1,
        placesOf: _placesOfFocus,
        child: text,
      );
    }
    final builder = widget.blockBuilder;
    if (content.blocks.isEmpty || builder == null) return text;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      spacing: FcSpace.x2,
      children: [
        if (content.span.toPlainText().trim().isNotEmpty) text,
        for (final blocks in _together(content.blocks)) builder(blocks),
      ],
    );
  }
}

List<List<md.Element>> _together(List<md.Element> blocks) {
  final result = <List<md.Element>>[];
  for (final block in blocks) {
    final before = result.lastOrNull;
    if (before != null &&
        webPictureAddress(before.last) != null &&
        webPictureAddress(block) != null) {
      before.add(block);
    } else {
      result.add([block]);
    }
  }
  return result;
}

/// Paints rounded boxes behind [ranges] of the paragraph that is its child.
class _CodeGround extends SingleChildRenderObjectWidget {
  const _CodeGround({
    required this.ranges,
    required this.color,
    required this.radius,
    required Widget super.child,
  });

  final List<TextRange> ranges;
  final Color color;
  final double radius;

  @override
  _RenderCodeGround createRenderObject(BuildContext context) =>
      _RenderCodeGround(ranges, color, radius);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderCodeGround renderObject,
  ) => renderObject.update(ranges, color, radius);
}

class _RenderCodeGround extends RenderProxyBox {
  _RenderCodeGround(this._ranges, this._color, this._radius);

  List<TextRange> _ranges;
  Color _color;
  double _radius;

  /// How far a box reaches beyond the letters. A space next to code is wider.
  static const _bleed = 2.5;

  void update(List<TextRange> ranges, Color color, double radius) {
    if (ranges == _ranges && color == _color && radius == _radius) return;
    _ranges = ranges;
    _color = color;
    _radius = radius;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child case final RenderParagraph paragraph) {
      final paint = Paint()..color = _color;
      final radius = Radius.circular(_radius);
      for (final range in _ranges) {
        final boxes = paragraph.getBoxesForSelection(
          TextSelection(baseOffset: range.start, extentOffset: range.end),
        );
        for (final box in boxes) {
          final rect = box.toRect();
          context.canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTRB(
                rect.left - _bleed,
                rect.top - 1,
                rect.right + _bleed,
                rect.bottom + 1,
              ).shift(offset),
              radius,
            ),
            paint,
          );
        }
      }
    }
    super.paint(context, offset);
  }
}
