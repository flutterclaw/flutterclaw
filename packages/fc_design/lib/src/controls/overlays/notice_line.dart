import 'package:flutter/widgets.dart';

import '../../foundation/metrics.dart';

/// Symbol, text and button. The button moves below a text that needs the width.
class NoticeLine extends StatelessWidget {
  const NoticeLine({
    required this.text,
    required this.icon,
    required this.action,
    required this.minHeight,
    this.fill = false,
    super.key,
  });

  final Widget text;
  final Widget? icon;
  final Widget? action;
  final double minHeight;

  /// Pushes the button to the end of all the width there is.
  final bool fill;

  @override
  Widget build(BuildContext context) {
    final large = MediaQuery.textScalerOf(context).scale(10) > 13.5;
    final line = Row(
      mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
      children: [
        if (icon case final icon?) ...[icon, const SizedBox(width: FcSpace.x3)],
        Flexible(
          fit: fill ? FlexFit.tight : FlexFit.loose,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: FcSpace.x3),
            child: text,
          ),
        ),
        if (action != null && !large) ...[
          const SizedBox(width: FcSpace.x2),
          action!,
        ],
      ],
    );
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: minHeight),
      child: action == null || !large
          ? line
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [line, action!],
            ),
    );
  }
}
