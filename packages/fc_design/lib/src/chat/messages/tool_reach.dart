import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Below a message is a line of buttons that is lower than a finger. What is
/// missing is taken from the last pixels of the message, because the next one may
/// begin right after the gap.
///
/// [child] is a column whose last child are the buttons.
class ToolReach extends SingleChildRenderObjectWidget {
  const ToolReach({required this.above, required super.child, super.key});

  /// How far the buttons reach into the message.
  final double above;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderToolReach(above);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderToolReach).above = above;
}

class _RenderToolReach extends RenderProxyBox {
  _RenderToolReach(this.above);

  double above;

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    if ((child as RenderFlex?)?.lastChild case final tools?) {
      final start = (tools.parentData! as FlexParentData).offset;
      if (position.dy < start.dy && position.dy >= start.dy - above) {
        final hit = result.addWithPaintOffset(
          offset: start,
          position: Offset(position.dx, start.dy),
          hitTest: (result, transformed) =>
              tools.hitTest(result, position: transformed),
        );
        if (hit) return true;
      }
    }
    return super.hitTestChildren(result, position: position);
  }
}
