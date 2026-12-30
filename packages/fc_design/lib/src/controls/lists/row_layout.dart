import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../../foundation/large_text.dart';

enum RowSlot { leading, title, value, subtitle, trailing }

/// The measures of a row, which differ between the platforms.
@immutable
final class RowMetrics {
  /// A row of Material with a supporting text.
  const RowMetrics.twoLines()
    : this(
        start: 16,
        end: 16,
        vertical: 10,
        minHeight: 72,
        gap: 16,
        leadingWidth: 24,
        lineGap: 0,
        topAlignFrom: 72,
      );

  const RowMetrics({
    required this.start,
    required this.end,
    required this.vertical,
    required this.minHeight,
    required this.gap,
    required this.leadingWidth,
    required this.lineGap,
    required this.topAlignFrom,
  });

  static const ios = RowMetrics(
    start: 16,
    end: 16,
    vertical: 9,
    minHeight: 52,
    gap: 12,
    leadingWidth: 30,
    lineGap: 1,
    topAlignFrom: double.infinity,
  );
  static final _iosLarge = ios.large;

  static const material = RowMetrics(
    start: 16,
    end: 16,
    vertical: 10,
    minHeight: 56,
    gap: 16,
    leadingWidth: 24,
    lineGap: 0,
    topAlignFrom: 72,
  );

  /// For large text on iOS, whose rows have many lines: the thing at the start
  /// belongs to the first of them.
  RowMetrics get large => RowMetrics(
    start: start,
    end: end,
    vertical: vertical,
    minHeight: minHeight,
    gap: gap,
    leadingWidth: leadingWidth,
    lineGap: lineGap,
    topAlignFrom: minHeight,
  );

  /// Those of a grouped list on iOS.
  static RowMetrics iosOf(BuildContext context) =>
      hasLargeText(context) ? _iosLarge : ios;

  final double start;
  final double end;

  /// Above and below the text.
  final double vertical;
  final double minHeight;
  final double gap;

  /// Narrower things at the start are centered in this width, so that the texts
  /// of a group line up.
  final double leadingWidth;

  /// Between title and subtitle.
  final double lineGap;

  /// From this height of the text on, the thing at the start stays at the top.
  final double topAlignFrom;
}

/// Lays out a row in one pass.
///
/// The value stands at the end of the title's line if both fit there, and below
/// the title if not, which is what happens with long values, long words and large
/// text. A description of several lines goes on below it, over the whole width.
///
/// With very large text, and when a word would be torn apart, the text gets the whole
/// width: what leads stands above it, and if that is not enough, the control at the
/// end stands below. A button stands below at every size when it would leave a long
/// text less than half of the row. No combination of rows and columns can decide that
/// without building twice.
class RowLayout
    extends SlottedMultiChildRenderObjectWidget<RowSlot, RenderBox> {
  const RowLayout({
    required this.metrics,
    required this.title,
    this.leading,
    this.value,
    this.subtitle,
    this.trailing,
    this.trailingOverhang = 0,
    this.separator = BorderSide.none,
    super.key,
  });

  final RowMetrics metrics;
  final Widget title;
  final Widget? leading;
  final Widget? value;
  final Widget? subtitle;
  final Widget? trailing;

  /// How far [trailing] reaches into the empty space at the end of the row. The
  /// sign of a button then stands where a sign without a button does. More than
  /// nothing says that [trailing] is made of signs only.
  final double trailingOverhang;

  /// Drawn at the bottom, from the start of the text.
  final BorderSide separator;

  @override
  Iterable<RowSlot> get slots => RowSlot.values;

  @override
  Widget? childForSlot(RowSlot slot) => switch (slot) {
    RowSlot.leading => leading,
    RowSlot.title => title,
    RowSlot.value => value,
    RowSlot.subtitle => subtitle,
    RowSlot.trailing => trailing,
  };

  @override
  RenderRowLayout createRenderObject(BuildContext context) => RenderRowLayout(
    metrics: metrics,
    trailingOverhang: trailingOverhang,
    separator: separator,
    textDirection: Directionality.of(context),
    textScale: _scaleOf(context),
  );

  @override
  void updateRenderObject(BuildContext context, RenderRowLayout renderObject) =>
      renderObject
        ..metrics = metrics
        ..trailingOverhang = trailingOverhang
        ..separator = separator
        ..textDirection = Directionality.of(context)
        ..textScale = _scaleOf(context);

  static double _scaleOf(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(10) / 10;
}

/// A text of a row that has one line at most.
///
/// It ends with an ellipsis where its room ends, and none of its words is torn. But
/// a paragraph of one line says that it needs the width of all its words, and what
/// leads would stand above it for that.
class CutLine extends SingleChildRenderObjectWidget {
  const CutLine({required Widget super.child, super.key});

  /// [text] as it is when it may have more than one of [lines].
  static Widget of(Widget text, {required int? lines}) =>
      lines == 1 ? CutLine(child: text) : text;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderCutLine();
}

class _RenderCutLine extends RenderProxyBox {
  @override
  double computeMinIntrinsicWidth(double height) => 0;
}

typedef _Placed = ({Size size, Map<RowSlot, Offset> at, double textStart});

class RenderRowLayout extends RenderBox
    with SlottedContainerRenderObjectMixin<RowSlot, RenderBox> {
  RenderRowLayout({
    required this._metrics,
    required this._trailingOverhang,
    required this._separator,
    required this._textDirection,
    required this._textScale,
  });

  RowMetrics _metrics;
  set metrics(RowMetrics value) {
    if (value == _metrics) return;
    _metrics = value;
    markNeedsLayout();
  }

  double _trailingOverhang;
  set trailingOverhang(double value) {
    if (value == _trailingOverhang) return;
    _trailingOverhang = value;
    markNeedsLayout();
  }

  BorderSide _separator;
  set separator(BorderSide value) {
    if (value == _separator) return;
    _separator = value;
    markNeedsPaint();
  }

  TextDirection _textDirection;
  set textDirection(TextDirection value) {
    if (value == _textDirection) return;
    _textDirection = value;
    markNeedsLayout();
  }

  double _textScale;
  set textScale(double value) {
    if (value == _textScale) return;
    _textScale = value;
    markNeedsLayout();
  }

  /// From here on every row is stacked, so that those of a list look alike.
  static const double _alwaysStacked = 2.5;

  /// Below, no word of the app is wider than a row, and measuring them all would
  /// cost every list for nothing.
  static const double _wordsFit = 1.3;

  /// What is narrower, such as an arrow, does not get a line of its own. It moves to
  /// the one of what leads.
  static const double _slim = 24;

  /// Where the text starts, from the edge at which lines start.
  var _textStart = 0.0;

  static const double _valueGap = 12;
  static const double _stackGap = 8;

  /// Whether [room] is less than half of [width] and one of [texts] would become
  /// a tall and narrow column in it. Beside signs alone two lines are none,
  /// unless a word is torn: below the text they would stand by themselves.
  static bool _isSqueezed(
    List<RenderBox?> texts,
    double room,
    double width, {
    required bool isBesideSigns,
  }) =>
      room < width / 2 &&
      texts.nonNulls.any((text) {
        final wanted = text.getMaxIntrinsicWidth(double.infinity);
        if (!isBesideSigns) return wanted > room;
        return wanted > 2 * room ||
            wanted > room && text.getMinIntrinsicWidth(double.infinity) > room;
      });

  _Placed _place(
    BoxConstraints constraints,
    ChildLayouter layout,
    double? Function(RenderBox child, BoxConstraints constraints) baseline,
  ) {
    final m = _metrics;
    final leading = childForSlot(RowSlot.leading);
    final title = childForSlot(RowSlot.title)!;
    final value = childForSlot(RowSlot.value);
    final subtitle = childForSlot(RowSlot.subtitle);
    final trailing = childForSlot(RowSlot.trailing);
    final width = constraints.hasBoundedWidth
        ? constraints.maxWidth
        : computeMaxIntrinsicWidth(double.infinity);

    var start = m.start;
    var leadingSize = Size.zero;
    var leadingAt = start;
    if (leading != null) {
      leadingSize = layout(leading, BoxConstraints(maxWidth: width / 2));
      final slot = math.max(leadingSize.width, m.leadingWidth);
      leadingAt = start + (slot - leadingSize.width) / 2;
      start += slot + m.gap;
    }
    var end = width - m.end;
    final overhang = _trailingOverhang;
    var trailingSize = Size.zero;
    if (trailing != null) {
      trailingSize = layout(trailing, BoxConstraints(maxWidth: width / 2));
      end += overhang - trailingSize.width;
    }
    if (trailingSize.width > 0) end -= _valueGap;

    // Large text: is there room for its words?
    var above = 0.0;
    var isTorn = false;
    if (_textScale > _wordsFit && (leading != null || trailing != null)) {
      final word = [title, ?value, ?subtitle]
          .map((text) => text.getMinIntrinsicWidth(double.infinity))
          .reduce(math.max);
      if (leadingSize.width > 0 &&
          (_textScale > _alwaysStacked || word > end - start)) {
        above = leadingSize.height + _stackGap;
        start = m.start;
        leadingAt = start;
      }
      isTorn = word > end - start;
    }
    var below = 0.0;
    var besideLeading = false;
    final isSlim = trailingSize.width <= _slim;
    if (!isSlim) {
      // Its own words may need more than the half it can have beside the text.
      final isCut =
          trailingSize.width > width / 2 - 1 &&
          trailing!.getMinIntrinsicWidth(double.infinity) > width / 2;
      if (isTorn ||
          isCut ||
          _isSqueezed(
            [title, value, subtitle],
            end - start,
            width,
            isBesideSigns: overhang > 0,
          )) {
        end = width - m.end;
        if (isCut) {
          trailingSize = layout(
            trailing,
            BoxConstraints(maxWidth: end - start),
          );
        }
        below = trailingSize.height + _stackGap;
      }
    } else if (trailingSize.width > 0 && isTorn && above > 0) {
      besideLeading = true;
      end = width - m.end;
    }
    final room = math.max<double>(0, end - start);

    // The title and the value.
    var beside = false;
    var valueSize = Size.zero;
    var titleRoom = room;
    if (value != null) {
      final wanted = value.getMaxIntrinsicWidth(double.infinity);
      beside =
          title.getMaxIntrinsicWidth(double.infinity) + _valueGap + wanted <=
          room;
      final limit = BoxConstraints(maxWidth: beside ? wanted + 0.5 : room);
      valueSize = layout(value, limit);
      if (beside) titleRoom = room - valueSize.width - _valueGap;
    }
    final titleLimit = BoxConstraints(maxWidth: titleRoom);
    final titleSize = layout(title, titleLimit);
    // Otherwise the value stands in the middle of both lines.
    final onFirstLine =
        subtitle == null ||
        _textScale > _wordsFit ||
        subtitle.getMaxIntrinsicWidth(double.infinity) > titleRoom;
    var text = titleSize.height;
    var valueY = 0.0;
    if (value != null && !beside) {
      valueY = text;
      text += valueSize.height;
    }
    var subtitleY = 0.0;
    var subtitleSize = Size.zero;
    if (subtitle != null) {
      subtitleY = text + m.lineGap;
      // A long text needs the width below the value too.
      subtitleSize = layout(
        subtitle,
        onFirstLine ? BoxConstraints(maxWidth: room) : titleLimit,
      );
      text = subtitleY + subtitleSize.height;
    }

    final height = constraints.constrainHeight(
      [
        m.minHeight,
        above + text + below + 2 * m.vertical,
        leadingSize.height + 2 * 8,
        trailingSize.height,
      ].reduce(math.max),
    );
    final top = (height - above - text - below) / 2;
    final textTop = top + above;
    if (value != null && beside) {
      if (onFirstLine) {
        // On the same line as the title, whatever the sizes of the two are.
        final a = baseline(title, titleLimit);
        final b = baseline(
          value,
          BoxConstraints(maxWidth: valueSize.width + 0.5),
        );
        valueY = a == null || b == null
            ? (titleSize.height - valueSize.height) / 2
            : a - b;
      } else {
        valueY = (text - valueSize.height) / 2;
      }
    }
    double middle(Size size) => (height - size.height) / 2;
    // Beside the text, not beside a button below it.
    var leadingY = above > 0
        ? top
        : math.max(8.0, middle(leadingSize) - below / 2);
    if (leading != null && above == 0 && text > m.topAlignFrom) {
      // In the middle of the first line, two thirds of the way to its baseline.
      final line = (baseline(title, titleLimit) ?? 0) * 0.66;
      leadingY = (textTop + line - leadingSize.height / 2).clamp(8.0, leadingY);
    }

    Offset at(double x, double y, Size size) => Offset(
      _textDirection == TextDirection.ltr ? x : width - x - size.width,
      y,
    );
    return (
      size: Size(width, height),
      textStart: start,
      at: {
        if (leading != null)
          RowSlot.leading: at(leadingAt, leadingY, leadingSize),
        RowSlot.title: at(start, textTop, titleSize),
        if (value != null)
          RowSlot.value: at(
            beside ? end - valueSize.width : start,
            textTop + valueY,
            valueSize,
          ),
        if (subtitle != null)
          RowSlot.subtitle: at(start, textTop + subtitleY, subtitleSize),
        if (trailing != null)
          RowSlot.trailing: at(
            width - m.end + overhang - trailingSize.width,
            below > 0
                ? textTop + text + _stackGap
                : besideLeading
                ? top + (leadingSize.height - trailingSize.height) / 2
                : beside && subtitle != null && onFirstLine && isSlim
                // An arrow belongs to the value.
                ? textTop +
                      valueY +
                      (valueSize.height - trailingSize.height) / 2
                : above > 0
                ? textTop + (text - trailingSize.height) / 2
                : middle(trailingSize),
            trailingSize,
          ),
      },
    );
  }

  @override
  void performLayout() {
    final placed = _place(
      constraints,
      ChildLayoutHelper.layoutChild,
      (child, _) =>
          child.getDistanceToBaseline(TextBaseline.alphabetic, onlyReal: true),
    );
    size = constraints.constrain(placed.size);
    _textStart = placed.textStart;
    for (final MapEntry(key: slot, value: offset) in placed.at.entries) {
      (childForSlot(slot)!.parentData! as BoxParentData).offset = offset;
    }
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.constrain(
    _place(
      constraints,
      ChildLayoutHelper.dryLayoutChild,
      (child, limits) => child.getDryBaseline(limits, TextBaseline.alphabetic),
    ).size,
  );

  double _sum(double Function(RenderBox child) of) {
    final leading = childForSlot(RowSlot.leading);
    final value = childForSlot(RowSlot.value);
    final subtitle = childForSlot(RowSlot.subtitle);
    final trailing = childForSlot(RowSlot.trailing);
    final line =
        of(childForSlot(RowSlot.title)!) +
        (value == null ? 0 : _valueGap + of(value));
    return _metrics.start +
        _metrics.end +
        (leading == null
            ? 0
            : math.max(of(leading), _metrics.leadingWidth) + _metrics.gap) +
        math.max(line, subtitle == null ? 0 : of(subtitle)) +
        (trailing == null ? 0 : of(trailing) + _valueGap);
  }

  @override
  double computeMinIntrinsicWidth(double height) =>
      _sum((child) => child.getMinIntrinsicWidth(double.infinity));

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _sum((child) => child.getMaxIntrinsicWidth(double.infinity));

  @override
  double computeMinIntrinsicHeight(double width) =>
      getDryLayout(BoxConstraints(maxWidth: width)).height;

  @override
  double computeMaxIntrinsicHeight(double width) =>
      computeMinIntrinsicHeight(width);

  @override
  void paint(PaintingContext context, Offset offset) {
    for (final child in children) {
      context.paintChild(
        child,
        offset + (child.parentData! as BoxParentData).offset,
      );
    }
    if (_separator.style == BorderStyle.none || _separator.width == 0) return;
    final y = size.height - _separator.width;
    final to = size.width - _metrics.end;
    context.canvas.drawRect(
      (_textDirection == TextDirection.ltr
              ? Rect.fromLTRB(_textStart, y, to, size.height)
              : Rect.fromLTRB(
                  _metrics.end,
                  y,
                  size.width - _textStart,
                  size.height,
                ))
          .shift(offset),
      Paint()..color = _separator.color,
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final child in children) {
      final hit = result.addWithPaintOffset(
        offset: (child.parentData! as BoxParentData).offset,
        position: position,
        hitTest: (result, transformed) =>
            child.hitTest(result, position: transformed),
      );
      if (hit) return true;
    }
    return false;
  }
}
