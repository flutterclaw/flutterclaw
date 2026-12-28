import 'package:flutter/widgets.dart';

import '../foundation/motion.dart';
import '../foundation/theme.dart';

/// Follows a change of the size of [child] softly, so that what is next to it does
/// not jump. At once with reduced motion.
class SoftSize extends StatelessWidget {
  const SoftSize({
    required this.child,
    this.alignment = AlignmentDirectional.topStart,
    this.clip = Clip.hardEdge,
    this.onEnd,
    super.key,
  });

  final AlignmentGeometry alignment;
  final Clip clip;

  /// Called when a new size is reached that was not reached at once.
  final VoidCallback? onEnd;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final motion = context.fc.motion;
    // AnimatedSize cannot handle a duration of zero.
    if (motion.reduced) return child;
    return AnimatedSize(
      duration: motion.duration(FcMove.quick),
      curve: motion.curve,
      alignment: alignment,
      clipBehavior: clip,
      onEnd: onEnd,
      child: child,
    );
  }
}
