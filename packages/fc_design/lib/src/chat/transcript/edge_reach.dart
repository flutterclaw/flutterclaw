import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../../foundation/metrics.dart';

/// Air around a message that belongs to it for a finger: a touch there counts for
/// what is at the nearest edge. The buttons below a message are drawn as small as
/// its text and stand close to it, and are still large enough to hit.
class EdgeReach extends SingleChildRenderObjectWidget {
  const EdgeReach({required this.below, required super.child, super.key});

  /// Space after the message.
  final double below;

  /// On both sides, which every margin has.
  static const double width = FcSpace.x4;

  EdgeInsets get _padding =>
      EdgeInsets.only(left: width, right: width, bottom: below);

  @override
  RenderPadding createRenderObject(BuildContext context) =>
      _RenderEdgeReach(padding: _padding);

  @override
  void updateRenderObject(BuildContext context, RenderPadding renderObject) =>
      renderObject.padding = _padding;
}

class _RenderEdgeReach extends RenderPadding {
  _RenderEdgeReach({required super.padding});

  /// No more than this below, or a tap between two messages would hit the upper.
  static const double _most = FcSpace.x4;

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final child = this.child;
    if (child == null) return false;
    final area = (child.parentData! as BoxParentData).offset & child.size;
    if (area.isEmpty || position.dy >= area.bottom + _most) return false;
    return super.hitTestChildren(
      result,
      position: Offset(
        // The far edges are not inside of a box any more.
        position.dx.clamp(area.left, area.right - 0.01),
        position.dy.clamp(area.top, area.bottom - 0.01),
      ),
    );
  }
}
