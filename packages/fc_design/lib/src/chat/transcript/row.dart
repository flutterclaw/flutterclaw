import 'package:flutter/widgets.dart';

import '../../foundation/metrics.dart';
import 'entrance.dart';

/// One message in its column: as wide as a line can be read, beside what the
/// screen covers.
class TranscriptRow extends StatelessWidget {
  const TranscriptRow({
    required this.below,
    required this.onEntrance,
    required this.child,
    super.key,
  });

  /// Space after the message.
  final double below;

  /// Asked once, whether the message rises into its place.
  final bool Function() onEntrance;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final margin = FcWidth.of(context).margin;
    final insets = MediaQuery.paddingOf(context);
    return Padding(
      padding: EdgeInsets.only(
        left: margin + insets.left,
        right: margin + insets.right,
        bottom: below,
      ),
      child: Align(
        alignment: Alignment.topCenter,
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: FcSpace.column),
          child: SizedBox(
            width: double.infinity,
            child: Entrance(
              play: onEntrance,
              child: MediaQuery.removePadding(
                context: context,
                removeLeft: true,
                removeTop: true,
                removeRight: true,
                removeBottom: true,
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
