import 'package:flutter/widgets.dart';

import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import 'copy_button.dart';

/// The line on top of a well: what is in it, and a button that copies that.
class WellHeader extends StatelessWidget {
  const WellHeader({
    required this.label,
    required this.copy,
    this.extra,
    super.key,
  });

  final String label;

  /// The text to copy, read when the button is pressed.
  final String Function() copy;

  /// Before the button.
  final Widget? extra;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.only(
      start: FcSpace.x3,
      end: FcSpace.x1,
    ),
    child: Row(
      children: [
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.type.caption.copyWith(
              color: context.colors.textSecondary,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        ?extra,
        CopyButton(text: copy),
      ],
    ),
  );
}
