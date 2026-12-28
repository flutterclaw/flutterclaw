import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../../controls/button.dart';
import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';

/// Of the two answers that decide something. Android has a size for the one
/// action that matters on a page.
FcButtonSize answerSize(BuildContext context) =>
    context.fc.isApple ? FcButtonSize.regular : FcButtonSize.large;

/// The answers of a card: next to each other in the same width, or in their own
/// widths if only that fits, or below each other with the last one on top.
///
/// The last one is the one that says yes.
class ButtonRow extends MultiChildRenderObjectWidget {
  const ButtonRow({required super.children, super.key});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderButtonRow(Directionality.of(context), _stackGap(context));

  /// On iOS, with large text and in the large size a button fills its target, so
  /// nothing would be between two.
  double _stackGap(BuildContext context) =>
      context.fc.isApple ||
          MediaQuery.textScalerOf(context).scale(10) > 13 ||
          children.any(
            (child) => child is FcButton && child.size == FcButtonSize.large,
          )
      ? FcSpace.x2
      : 0;

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderButtonRow)
      ..direction = Directionality.of(context)
      ..stackGap = _stackGap(context);
  }
}

class _ButtonData extends ContainerBoxParentData<RenderBox> {}

class _RenderButtonRow extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _ButtonData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _ButtonData> {
  _RenderButtonRow(this._direction, this._stackGap);

  static const double _gap = FcSpace.x2;

  TextDirection _direction;
  set direction(TextDirection value) {
    if (_direction == value) return;
    _direction = value;
    markNeedsLayout();
  }

  double _stackGap;
  set stackGap(double value) {
    if (_stackGap == value) return;
    _stackGap = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _ButtonData) child.parentData = _ButtonData();
  }

  /// The widths in a row, or null if they must be stacked.
  List<double>? _widths(double available) {
    final natural = [
      for (final child in getChildrenAsList())
        child.getMaxIntrinsicWidth(double.infinity).ceilToDouble(),
    ];
    final room = available - _gap * (natural.length - 1);
    final each = room / natural.length;
    if (natural.reduce(math.max) <= each) {
      return List.filled(natural.length, each);
    }
    final rest = room - natural.fold(0, (sum, width) => sum + width);
    if (rest < 0) return null;
    return [for (final width in natural) width + rest / natural.length];
  }

  double _layout(
    BoxConstraints constraints,
    Size Function(RenderBox, BoxConstraints) measure,
    void Function(RenderBox, Offset)? place,
  ) {
    final children = getChildrenAsList();
    final width = constraints.maxWidth;
    final widths = _widths(width);
    if (widths == null) {
      var y = 0.0;
      for (final child in children.reversed) {
        final size = measure(child, BoxConstraints.tightFor(width: width));
        place?.call(child, Offset(0, y));
        // Their targets are higher than they look.
        y += size.height + _stackGap;
      }
      return y - _stackGap;
    }
    final heights = [
      for (final (index, child) in children.indexed)
        measure(child, BoxConstraints.tightFor(width: widths[index])).height,
    ];
    final height = heights.reduce(math.max);
    var x = 0.0;
    for (final (index, child) in children.indexed) {
      place?.call(
        child,
        Offset(
          _direction == TextDirection.ltr ? x : width - x - widths[index],
          (height - heights[index]) / 2,
        ),
      );
      x += widths[index] + _gap;
    }
    return height;
  }

  @override
  double computeMinIntrinsicWidth(double height) => getChildrenAsList().fold(
    0,
    (width, child) => math.max(width, child.getMinIntrinsicWidth(height)),
  );

  @override
  double computeMaxIntrinsicWidth(double height) => getChildrenAsList().fold(
    -_gap,
    (width, child) => width + _gap + child.getMaxIntrinsicWidth(height),
  );

  @override
  double computeMinIntrinsicHeight(double width) =>
      computeMaxIntrinsicHeight(width);

  @override
  double computeMaxIntrinsicHeight(double width) =>
      computeDryLayout(BoxConstraints.tightFor(width: width)).height;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.constrain(
    Size(
      constraints.maxWidth,
      _layout(constraints, (child, inner) => child.getDryLayout(inner), null),
    ),
  );

  @override
  void performLayout() {
    final height = _layout(constraints, (child, inner) {
      child.layout(inner, parentUsesSize: true);
      return child.size;
    }, (child, offset) => (child.parentData! as _ButtonData).offset = offset);
    size = constraints.constrain(Size(constraints.maxWidth, height));
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
