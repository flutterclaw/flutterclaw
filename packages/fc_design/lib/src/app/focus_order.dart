import 'package:flutter/widgets.dart';

import 'edge_frame.dart';

/// The way of the Tab key through the app: as it is read, and always in sight.
///
/// Flutter scrolls only in the direction of the move, and only to the edge of the
/// list. That edge lies under a bar, and whoever starts at the top again after
/// scrolling would be above the screen.
final class FcFocusOrder extends ReadingOrderTraversalPolicy {
  FcFocusOrder() : super(requestFocusCallback: move);

  /// For other orders of a part of the app.
  static void move(
    FocusNode node, {
    ScrollPositionAlignmentPolicy? alignmentPolicy,
    double? alignment,
    Duration? duration,
    Curve? curve,
  }) {
    node.requestFocus();
    final context = node.context;
    if (context?.findRenderObject() case final RenderBox box when box.hasSize) {
      box.showOnScreen(
        rect: focusScrollPadding(context!).inflateRect(Offset.zero & box.size),
      );
    }
  }
}
