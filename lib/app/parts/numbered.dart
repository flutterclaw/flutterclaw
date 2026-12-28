import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

/// A step with its [number] beside it, or above it when the letters are so large
/// that the words need the whole width.
class Numbered extends StatelessWidget {
  const Numbered({required this.number, required this.child, super.key});

  final Widget number;
  final Widget child;

  @override
  Widget build(BuildContext context) => hasHugeText(context)
      ? Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          spacing: FcSpace.x1,
          children: [
            number,
            SizedBox(width: double.infinity, child: child),
          ],
        )
      : Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: FcSpace.x3,
          children: [
            number,
            Expanded(child: child),
          ],
        );
}
