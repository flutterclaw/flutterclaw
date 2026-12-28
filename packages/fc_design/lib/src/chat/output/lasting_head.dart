import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import '../transcript/position.dart';
import 'code_block.dart';

/// The head of a well and what is in it. While a long one is scrolled, its head
/// stays at the upper edge of the page until the well ends, so that the button that
/// copies is there wherever one reads.
///
/// Scrolling lays nothing out: only the place in which the head is painted changes.
class LastingHead extends StatelessWidget {
  const LastingHead({required this.head, required this.body, super.key});

  final Widget head;
  final Widget body;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return _LastingHead(
      position: Scrollable.maybeOf(context, axis: Axis.vertical)?.position,
      ground: Color.alphaBlend(
        CodeWell.groundOf(context),
        colors.isDark ? colors.card : colors.page,
      ),
      line: colors.line,
      children: [head, body],
    );
  }
}

class _LastingHead extends MultiChildRenderObjectWidget {
  const _LastingHead({
    required this.position,
    required this.ground,
    required this.line,
    required super.children,
  });

  final ScrollPosition? position;
  final Color ground;
  final Color line;

  @override
  _RenderLastingHead createRenderObject(BuildContext context) =>
      _RenderLastingHead(position, ground, line);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderLastingHead renderObject,
  ) => renderObject
    ..position = position
    ..ground = ground
    ..line = line;
}

class _HeadData extends ContainerBoxParentData<RenderBox> {}

class _RenderLastingHead extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _HeadData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _HeadData> {
  _RenderLastingHead(this._position, this._ground, this._line);

  ScrollPosition? _position;
  set position(ScrollPosition? value) {
    if (_position == value) return;
    if (attached) {
      _position?.removeListener(markNeedsPaint);
      value?.addListener(markNeedsPaint);
    }
    _position = value;
    markNeedsPaint();
  }

  Color _ground;
  set ground(Color value) {
    if (_ground == value) return;
    _ground = value;
    markNeedsPaint();
  }

  Color _line;
  set line(Color value) {
    if (_line == value) return;
    _line = value;
    markNeedsPaint();
  }

  RenderBox get _head => firstChild!;
  RenderBox get _body => lastChild!;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _HeadData) child.parentData = _HeadData();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _position?.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _position?.removeListener(markNeedsPaint);
    super.detach();
  }

  static BoxConstraints _inner(BoxConstraints constraints) => BoxConstraints(
    minWidth: constraints.minWidth,
    maxWidth: constraints.maxWidth,
  );

  @override
  void performLayout() {
    final inner = _inner(constraints);
    _head.layout(inner, parentUsesSize: true);
    _body.layout(inner, parentUsesSize: true);
    (_head.parentData! as _HeadData).offset = Offset.zero;
    (_body.parentData! as _HeadData).offset = Offset(0, _head.size.height);
    size = constraints.constrain(
      Size(
        math.max(_head.size.width, _body.size.width),
        _head.size.height + _body.size.height,
      ),
    );
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final inner = _inner(constraints);
    final head = _head.getDryLayout(inner);
    final body = _body.getDryLayout(inner);
    return constraints.constrain(
      Size(math.max(head.width, body.width), head.height + body.height),
    );
  }

  @override
  double computeMinIntrinsicHeight(double width) =>
      _head.getMinIntrinsicHeight(width) + _body.getMinIntrinsicHeight(width);

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _head.getMaxIntrinsicHeight(width) + _body.getMaxIntrinsicHeight(width);

  @override
  double computeMinIntrinsicWidth(double height) => math.max(
    _head.getMinIntrinsicWidth(height),
    _body.getMinIntrinsicWidth(height),
  );

  @override
  double computeMaxIntrinsicWidth(double height) => math.max(
    _head.getMaxIntrinsicWidth(height),
    _body.getMaxIntrinsicWidth(height),
  );

  /// How far the head is below its own place. Places on the screen are only known
  /// once everything has been laid out.
  double _findShift() {
    final position = _position;
    // It ends where the round corners begin.
    final most = _body.size.height - FcSpace.x3;
    if (position == null || most <= 0) return 0;
    final area = position.context.notificationContext?.findRenderObject();
    if (area is! RenderBox || !area.attached) return 0;
    final inset = position is TranscriptPosition
        ? position.topInset - FcSpace.x3
        : 0.0;
    final top = localToGlobal(Offset.zero, ancestor: area).dy;
    return (inset - top).clamp(0.0, most);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final data = _head.parentData! as _HeadData;
    final shift = _findShift();
    if (shift != data.offset.dy) {
      data.offset = Offset(0, shift);
      markNeedsSemanticsUpdate();
    }
    context.paintChild(_body, offset + (_body.parentData! as _HeadData).offset);
    if (shift > 0) {
      final strip = offset + data.offset & Size(size.width, _head.size.height);
      context.canvas
        ..drawRect(strip, Paint()..color = _ground)
        ..drawRect(
          Rect.fromLTRB(
            strip.left,
            strip.bottom - 1,
            strip.right,
            strip.bottom,
          ),
          Paint()..color = _line,
        );
    }
    context.paintChild(_head, offset + data.offset);
  }

  /// The head is above the code.
  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final child in [_head, _body]) {
      final offset = (child.parentData! as _HeadData).offset;
      final isHit = result.addWithPaintOffset(
        offset: offset,
        position: position,
        hitTest: (result, place) => child.hitTest(result, position: place),
      );
      // What is behind it is not for a finger.
      if (isHit || child == _head && (offset & _head.size).contains(position)) {
        return true;
      }
    }
    return false;
  }
}
