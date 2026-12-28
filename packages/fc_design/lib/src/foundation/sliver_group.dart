import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Slivers one after the other, like [SliverMainAxisGroup].
///
/// That one puts everything below the edge of the screen in the same place. A screen
/// reader goes from stop to stop by their places: after the last row on the screen it
/// would leave out some, and say a heading after what is below it.
class FcSliverGroup extends SliverMainAxisGroup {
  const FcSliverGroup({required super.slivers, super.key});

  @override
  RenderSliverMainAxisGroup createRenderObject(BuildContext context) =>
      _RenderGroup();
}

final class _RenderGroup extends RenderSliverMainAxisGroup {
  @override
  void performLayout() {
    super.performLayout();
    if (geometry!.scrollOffsetCorrection != null) return;
    assert(
      constraints.axisDirection == AxisDirection.down &&
          constraints.growthDirection == GrowthDirection.forward,
      'Only for lists that go down',
    );
    var place = -constraints.scrollOffset;
    for (var child = firstChild; child != null; child = childAfter(child)) {
      if (!child.geometry!.visible && place > 0) {
        (child.parentData! as SliverPhysicalParentData).paintOffset = Offset(
          0,
          place,
        );
      }
      place += child.geometry!.scrollExtent;
    }
  }
}
