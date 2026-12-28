import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../../foundation/metrics.dart';

enum ComposerSlot { field, plus, tools, button }

/// Where the parts of the capsule are.
///
/// At rest all are in one row. With [open] at 1 the text has the whole width and the
/// buttons are below it. The text field stays the same widget, or it would lose the
/// keyboard, and it is laid out once and not in every frame in between.
class ComposerLayout
    extends SlottedMultiChildRenderObjectWidget<ComposerSlot, RenderBox> {
  const ComposerLayout({
    required this.open,
    required this.stacked,
    required this.field,
    required this.plus,
    required this.tools,
    required this.button,
    this.line = 0,
    this.room = double.infinity,
    super.key,
  });

  /// From 0 to 1, and a little beyond on a spring.
  final double open;

  /// What [open] moves to.
  final bool stacked;

  final Widget field;
  final Widget plus;

  /// Between the plus and the round button, only while it is stacked.
  final Widget? tools;
  final Widget button;

  /// How high [field] is with one line. In one row the buttons stand in the middle
  /// of the last line, also when large text makes it higher than they are.
  final double line;

  /// How high it should be at most. The text scrolls then, but one line of it is
  /// always there.
  final double room;

  @override
  Iterable<ComposerSlot> get slots => ComposerSlot.values;

  /// The Tab key goes from slot to slot. By their places it would find the plus
  /// after the text while the text has the focus, and before it afterwards, and
  /// never get further.
  @override
  Widget? childForSlot(ComposerSlot slot) {
    final child = switch (slot) {
      ComposerSlot.field => field,
      ComposerSlot.plus => plus,
      ComposerSlot.tools => tools,
      ComposerSlot.button => button,
    };
    return child == null
        ? null
        : FocusTraversalOrder(
            order: NumericFocusOrder(slot.index.toDouble()),
            child: child,
          );
  }

  @override
  RenderComposerLayout createRenderObject(BuildContext context) =>
      RenderComposerLayout(
        open,
        stacked,
        line,
        room,
        Directionality.of(context),
      );

  @override
  void updateRenderObject(
    BuildContext context,
    RenderComposerLayout renderObject,
  ) => renderObject
    ..open = open
    ..stacked = stacked
    ..line = line
    ..room = room
    ..direction = Directionality.of(context);
}

class RenderComposerLayout extends RenderBox
    with SlottedContainerRenderObjectMixin<ComposerSlot, RenderBox> {
  RenderComposerLayout(
    this._open,
    this._stacked,
    this._line,
    this._room,
    this._direction,
  );

  /// Between the edge of the capsule and its buttons.
  static const double inset = 6;

  /// Between the edge of the capsule and the text above the buttons.
  static const double _margin = FcSpace.x4;

  double _open;
  set open(double value) {
    if (_open == value) return;
    _open = value;
    markNeedsLayout();
  }

  bool _stacked;
  set stacked(bool value) {
    if (_stacked == value) return;
    _stacked = value;
    markNeedsLayout();
  }

  double _line;
  set line(double value) {
    if (_line == value) return;
    _line = value;
    markNeedsLayout();
  }

  double _room;
  set room(double value) {
    if (_room == value) return;
    _room = value;
    markNeedsLayout();
  }

  TextDirection _direction;
  set direction(TextDirection value) {
    if (_direction == value) return;
    _direction = value;
    markNeedsLayout();
  }

  double _layout(
    BoxConstraints constraints,
    Size Function(RenderBox child, BoxConstraints constraints) measure,
    void Function(RenderBox child, double start, double top, double width)?
    place,
  ) {
    final plus = childForSlot(ComposerSlot.plus)!;
    final button = childForSlot(ComposerSlot.button)!;
    final field = childForSlot(ComposerSlot.field)!;
    final tools = childForSlot(ComposerSlot.tools);
    final width = constraints.maxWidth;
    const loose = BoxConstraints();
    final plusSize = measure(plus, loose);
    final buttonSize = measure(button, loose);
    final between = math.max(
      0.0,
      width - 2 * inset - plusSize.width - buttonSize.width,
    );
    final fieldWidth = _stacked
        ? math.max(0.0, width - 2 * _margin)
        : math.max(0.0, between - FcSpace.x1);
    final toolsSize = tools == null
        ? Size.zero
        : measure(tools, BoxConstraints(maxWidth: between));
    final bar = math.max(
      math.max(plusSize.height, buttonSize.height),
      toolsSize.height,
    );
    final most =
        math.min(_room, constraints.maxHeight) -
        2 * inset -
        (_stacked ? bar : 0);
    final text = measure(
      field,
      BoxConstraints(
        minWidth: fieldWidth,
        maxWidth: fieldWidth,
        maxHeight: math.max(bar, most),
      ),
    );

    final row = math.max(bar, text.height) + 2 * inset;
    // The text brings its own space above and below.
    final column = text.height + bar + 2 * inset;
    double at(double rest, double stacked) => rest + (stacked - rest) * _open;
    // A spring that overshoots may not make it lower than what is in it.
    final height = math.max(at(row, column), math.min(row, column));
    if (place != null) {
      final barTop =
          height - inset - bar - at(math.max(0, (_line - bar) / 2), 0);
      final lineTop = at(inset + (row - 2 * inset - text.height) / 2, inset);
      place(plus, inset, barTop + (bar - plusSize.height) / 2, plusSize.width);
      if (tools != null) {
        place(
          tools,
          inset + plusSize.width,
          barTop + (bar - toolsSize.height) / 2,
          toolsSize.width,
        );
      }
      place(
        button,
        width - inset - buttonSize.width,
        barTop + (bar - buttonSize.height) / 2,
        buttonSize.width,
      );
      place(field, at(inset + plusSize.width, _margin), lineTop, text.width);
    }
    return height;
  }

  @override
  void performLayout() {
    final width = constraints.maxWidth;
    final height = _layout(
      constraints,
      (child, inner) {
        child.layout(inner, parentUsesSize: true);
        return child.size;
      },
      (child, start, top, childWidth) =>
          (child.parentData! as BoxParentData).offset = Offset(
            _direction == TextDirection.ltr
                ? start
                : width - start - childWidth,
            top,
          ),
    );
    size = constraints.constrain(Size(width, height));
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.constrain(
    Size(
      constraints.maxWidth,
      _layout(constraints, (child, inner) => child.getDryLayout(inner), null),
    ),
  );

  @override
  double computeMinIntrinsicHeight(double width) =>
      computeDryLayout(BoxConstraints.tightFor(width: width)).height;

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
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final slot in ComposerSlot.values.reversed) {
      final child = childForSlot(slot);
      if (child == null) continue;
      final hit = result.addWithPaintOffset(
        offset: (child.parentData! as BoxParentData).offset,
        position: position,
        hitTest: (result, position) =>
            child.hitTest(result, position: position),
      );
      if (hit) return true;
    }
    return false;
  }
}
