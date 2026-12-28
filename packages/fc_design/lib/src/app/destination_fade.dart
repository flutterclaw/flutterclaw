import 'package:flutter/widgets.dart';

import '../foundation/motion.dart';
import '../foundation/theme.dart';
import 'pane_material.dart';

/// Lets a destination of Android appear on the ground of the window instead of
/// replacing the one before from one frame to the next. Costs nothing at rest.
class DestinationFade extends StatefulWidget {
  const DestinationFade({
    required this.selected,
    required this.child,
    super.key,
  });

  /// The id of the destination that is on the screen.
  final String selected;
  final Widget child;

  @override
  State<DestinationFade> createState() => _DestinationFadeState();
}

class _DestinationFadeState extends State<DestinationFade>
    with SingleTickerProviderStateMixin {
  late final _shown = AnimationController(vsync: this, value: 1);
  late final Animation<double> _opacity = _shown.drive(
    CurveTween(curve: Curves.easeOutCubic),
  );

  @override
  void didUpdateWidget(DestinationFade oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selected == oldWidget.selected) return;
    _shown
      ..duration = context.fc.motion.duration(FcMove.fade)
      ..forward(from: 0);
  }

  @override
  void dispose() {
    _shown.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: MaterialPane.groundOf(context),
    child: FadeTransition(
      opacity: _opacity,
      // It is there for a screen reader from the first frame.
      alwaysIncludeSemantics: true,
      child: widget.child,
    ),
  );
}
