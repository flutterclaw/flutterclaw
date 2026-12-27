import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import 'sheet_extent.dart';

/// For the list inside of a sheet: one gesture first raises the sheet and then
/// scrolls the list, and the other way around on the way back.
class SheetScrollController extends ScrollController {
  SheetScrollController(this.extent);

  final SheetExtent extent;

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _SheetScrollPosition(
    extent: extent,
    physics: physics.applyTo(const AlwaysScrollableScrollPhysics()),
    context: context,
    oldPosition: oldPosition,
  );
}

class _SheetScrollPosition extends ScrollPositionWithSingleContext {
  _SheetScrollPosition({
    required this.extent,
    required super.physics,
    required super.context,
    super.oldPosition,
  });

  final SheetExtent extent;

  @override
  ScrollHoldController hold(VoidCallback holdCancelCallback) {
    extent.hold();
    return super.hold(holdCancelCallback);
  }

  @override
  Drag drag(DragStartDetails details, VoidCallback dragCancelCallback) {
    extent.hold();
    return super.drag(details, dragCancelCallback);
  }

  @override
  void applyUserOffset(double delta) {
    var list = delta;
    if (delta < 0) {
      final room = math.max(0.0, extent.max - extent.height.value);
      final sheet = math.min(room, -delta);
      if (sheet > 0) extent.dragBy(sheet);
      list = delta + sheet;
    } else {
      final scrolled = math.max(0.0, pixels - minScrollExtent);
      list = math.min(scrolled, delta);
      if (delta > list) extent.dragBy(list - delta);
    }
    if (list != 0) super.applyUserOffset(list);
  }

  @override
  void goBallistic(double velocity) {
    if (!extent.isHeld) {
      super.goBallistic(velocity);
      return;
    }
    final resting = (extent.height.value - extent.max).abs() < 0.5;
    if (resting && (velocity >= 0 || pixels > minScrollExtent)) {
      // The sheet is where it belongs, so the list keeps the speed.
      extent.release(0);
      super.goBallistic(velocity);
    } else {
      extent.release(velocity);
      super.goBallistic(0);
    }
  }
}
