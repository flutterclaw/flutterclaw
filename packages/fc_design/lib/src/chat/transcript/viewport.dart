import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'position.dart';

/// A viewport whose content grows in both directions from its middle, and which
/// lets the [TranscriptPosition] decide where that leaves the reader.
class TranscriptViewport extends Viewport {
  TranscriptViewport({
    required TranscriptPosition super.offset,
    required Key super.center,
    required super.slivers,
    super.key,
  });

  @override
  RenderViewport createRenderObject(BuildContext context) =>
      RenderTranscriptViewport(
        axisDirection: axisDirection,
        crossAxisDirection: Viewport.getDefaultCrossAxisDirection(
          context,
          axisDirection,
        ),
        offset: offset,
      );
}

class RenderTranscriptViewport extends RenderViewport
    implements TranscriptLayout {
  RenderTranscriptViewport({
    required super.axisDirection,
    required super.crossAxisDirection,
    required super.offset,
  });

  TranscriptPosition get _position => offset as TranscriptPosition;

  @override
  double above = 0;
  @override
  double below = 0;

  @override
  void performLayout() {
    _position.startLayout(this);
    super.performLayout();
    _position.endLayout();
  }

  @override
  double layoutChildSequence({
    required RenderSliver? child,
    required double scrollOffset,
    required double overlap,
    required double layoutOffset,
    required double remainingPaintExtent,
    required double mainAxisExtent,
    required double crossAxisExtent,
    required GrowthDirection growthDirection,
    required RenderSliver? Function(RenderSliver child) advance,
    required double remainingCacheExtent,
    required double cacheOrigin,
  }) {
    // Every attempt begins with what is above the center.
    final isAbove = growthDirection == GrowthDirection.reverse;
    if (isAbove) above = below = 0;
    return super.layoutChildSequence(
      child: child,
      scrollOffset: scrollOffset,
      overlap: overlap,
      layoutOffset: layoutOffset,
      remainingPaintExtent: remainingPaintExtent,
      mainAxisExtent: mainAxisExtent,
      crossAxisExtent: crossAxisExtent,
      growthDirection: growthDirection,
      advance: advance,
      remainingCacheExtent:
          remainingCacheExtent + (isAbove ? 0 : _position.ahead),
      cacheOrigin: cacheOrigin,
    );
  }

  @override
  void updateOutOfBandData(
    GrowthDirection growthDirection,
    SliverGeometry childLayoutGeometry,
  ) {
    super.updateOutOfBandData(growthDirection, childLayoutGeometry);
    if (growthDirection == GrowthDirection.reverse) {
      above += childLayoutGeometry.scrollExtent;
    } else {
      below += childLayoutGeometry.scrollExtent;
    }
  }

  @override
  Iterable<TranscriptItemBox> get items sync* {
    for (var sliver = firstChild; sliver != null; sliver = childAfter(sliver)) {
      if (sliver is! RenderSliverMultiBoxAdaptor) continue;
      final reverse =
          sliver.constraints.growthDirection == GrowthDirection.reverse;
      for (
        var box = reverse ? sliver.lastChild : sliver.firstChild;
        box != null;
        box = reverse ? sliver.childBefore(box) : sliver.childAfter(box)
      ) {
        if (box is RenderTranscriptItem) yield box;
      }
    }
  }

  @override
  void measure(VoidCallback read) =>
      invokeLayoutCallback<BoxConstraints>((_) => read());
}

/// A list that tells the position about messages it throws away.
class TranscriptSliver extends SliverList {
  const TranscriptSliver({
    required super.delegate,
    required this.position,
    super.key,
  });

  final TranscriptPosition position;

  @override
  RenderSliverList createRenderObject(BuildContext context) =>
      RenderTranscriptSliver(
        childManager: context as SliverMultiBoxAdaptorElement,
        position: position,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    RenderTranscriptSliver renderObject,
  ) => renderObject.position = position;
}

class RenderTranscriptSliver extends RenderSliverList {
  RenderTranscriptSliver({required super.childManager, required this.position});

  TranscriptPosition position;

  @override
  void collectGarbage(int leadingGarbage, int trailingGarbage) {
    if (leadingGarbage > 0 || trailingGarbage > 0) {
      invokeLayoutCallback<SliverConstraints>((_) {
        // The layout has stopped before the last ones, so that they do not know
        // yet where they would be.
        var last = lastChild;
        for (var i = 0; i < trailingGarbage && last != null; i++) {
          last = childBefore(last);
        }
        for (var i = 0; i < trailingGarbage && last != null; i++) {
          final next = childAfter(last);
          // One that has just come has no size, and what follows it is below it.
          if (!last.hasSize) {
            last.layout(constraints.asBoxConstraints(), parentUsesSize: true);
          }
          if (next?.parentData
              case final SliverMultiBoxAdaptorParentData data) {
            data.layoutOffset = childScrollOffset(last)! + last.size.height;
          }
          if (next case final RenderTranscriptItem item) position.leave(item);
          last = next;
        }
        var first = firstChild;
        for (var i = 0; i < leadingGarbage && first != null; i++) {
          if (first case final RenderTranscriptItem item) position.leave(item);
          first = childAfter(first);
        }
      });
    }
    super.collectGarbage(leadingGarbage, trailingGarbage);
  }
}

/// One message in the list.
class TranscriptItem extends SingleChildRenderObjectWidget {
  const TranscriptItem({
    required this.id,
    required this.position,
    required super.child,
    super.key,
  });

  final String id;
  final TranscriptPosition position;

  @override
  RenderTranscriptItem createRenderObject(BuildContext context) =>
      RenderTranscriptItem(id, position);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderTranscriptItem renderObject,
  ) => renderObject
    ..id = id
    ..position = position;
}

class RenderTranscriptItem extends RenderProxyBox implements TranscriptItemBox {
  RenderTranscriptItem(this.id, this.position);

  @override
  String id;
  TranscriptPosition position;

  @override
  double extent = 0;
  double? _width;

  // A reply that grows must not paint its neighbors.
  @override
  bool get isRepaintBoundary => true;

  @override
  double? get top {
    final data = parentData;
    final sliver = parent;
    if (data is! SliverMultiBoxAdaptorParentData ||
        data.keptAlive ||
        sliver is! RenderSliver) {
      return null;
    }
    final offset = data.layoutOffset;
    if (offset == null) return null;
    return sliver.constraints.growthDirection == GrowthDirection.reverse
        ? -(offset + extent)
        : offset;
  }

  @override
  void performLayout() {
    if (_width != null && position.isCut(this)) {
      invokeLayoutCallback<BoxConstraints>((constraints) {
        position.look(this, sameWidth: constraints.maxWidth == _width);
      });
    }
    super.performLayout();
    _width = constraints.maxWidth;
    extent = size.height;
  }
}
