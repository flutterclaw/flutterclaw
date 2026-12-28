import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../foundation/metrics.dart';
import '../foundation/theme.dart';

/// A pane of a wide window of Android: a surface with round corners on the
/// ground that the rail stands on too. It runs into the lower edge, so that what
/// scrolls is not cut above the gesture area.
class MaterialPane extends StatelessWidget {
  const MaterialPane({
    required this.child,
    this.start = 0,
    this.end = 0,
    super.key,
  });

  /// Between two panes, and between a pane and the edge of the window.
  static const double gap = FcSpace.x2;

  /// Above what is in a pane.
  static const double _inner = FcSpace.x2;

  /// What the panes and the rail stand on.
  static Color groundOf(BuildContext context) => context.colors.well;

  /// Whether [context] is in a pane, which has the ground around it.
  static bool holds(BuildContext context) =>
      context.findAncestorWidgetOfExactType<MaterialPane>() != null;

  /// The space at its sides.
  final double start;
  final double end;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final top = math.max(media.padding.top, gap);
    return ColoredBox(
      color: groundOf(context),
      child: Padding(
        padding: EdgeInsetsDirectional.only(start: start, end: end, top: top),
        child: ClipRRect(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(context.fc.shape.sheet),
          ),
          child: MediaQuery(
            data: media.copyWith(
              size: Size(
                media.size.width - start - end,
                media.size.height - top,
              ),
              // Keeps titles and buttons out of the round corners.
              padding: media.padding.copyWith(top: _inner),
              viewPadding: media.viewPadding.copyWith(top: _inner),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}
