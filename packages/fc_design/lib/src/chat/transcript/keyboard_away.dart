import 'package:flutter/widgets.dart';

/// Puts the keyboard of the screen away when a finger pulls [child] down, or
/// touches it where nothing else answers.
class KeyboardAway extends StatelessWidget {
  const KeyboardAway({required this.child, super.key});

  final Widget child;

  /// The view tells about the keyboard. The frame of a page takes it out of what
  /// its content sees in `MediaQuery`.
  void _putAway(BuildContext context) {
    if (View.of(context).viewInsets.bottom > 0) {
      FocusManager.instance.primaryFocus?.unfocus();
    }
  }

  @override
  Widget build(
    BuildContext context,
  ) => NotificationListener<ScrollNotification>(
    onNotification: (notification) {
      // Where the text cannot move any further, a list may only report that
      // it was pulled beyond its end.
      final down = switch (notification) {
        ScrollUpdateNotification(dragDetails: _?, :final scrollDelta?) =>
          scrollDelta < 0,
        OverscrollNotification(dragDetails: _?, :final overscroll) =>
          overscroll < 0,
        _ => false,
      };
      if (down &&
          notification.depth == 0 &&
          notification.metrics.axis == Axis.vertical) {
        _putAway(context);
      }
      return false;
    },
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onTap: () => _putAway(context),
      // For content that does not scroll. A list inside takes the drag first.
      onVerticalDragUpdate: (details) {
        if (details.delta.dy > 0) _putAway(context);
      },
      child: child,
    ),
  );
}
