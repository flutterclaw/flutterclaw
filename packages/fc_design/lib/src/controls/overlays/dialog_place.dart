import 'dart:math' as math;

import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';

import '../../foundation/metrics.dart';

/// Where a dialog stands: in the middle of what the keyboard leaves of the window.
class DialogPlace extends StatelessWidget {
  const DialogPlace({
    required this.width,
    required this.margin,
    required this.label,
    required this.child,
    this.narrowest = 0,
    this.alignment = Alignment.center,
    super.key,
  });

  /// Greatest width.
  final double width;
  final double narrowest;
  final EdgeInsets margin;
  final Alignment alignment;

  /// Read when the dialog opens.
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final safe = EdgeInsets.fromLTRB(
      media.viewPadding.left,
      media.viewPadding.top,
      media.viewPadding.right,
      media.viewInsets.bottom > 0
          ? media.viewInsets.bottom
          : media.viewPadding.bottom,
    );
    final isLow = media.size.height - safe.vertical < 280;
    return Padding(
      padding:
          safe +
          (isLow
              ? margin.copyWith(
                  top: math.min(margin.top, FcSpace.x2),
                  bottom: math.min(margin.bottom, FcSpace.x2),
                )
              : margin),
      child: Align(
        alignment: alignment,
        child: ConstrainedBox(
          constraints: BoxConstraints(minWidth: narrowest, maxWidth: width),
          child: Semantics(
            scopesRoute: true,
            namesRoute: true,
            explicitChildNodes: true,
            role: SemanticsRole.alertDialog,
            label: label,
            // A tap next to the content belongs to the dialog, not to the page.
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              onTap: () {},
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

/// What a dialog says and asks for, above its buttons. Beside the keyboard of a
/// phone held sideways there is no room for both: then the buttons come after the
/// field, and what is typed can be seen.
class DialogColumn extends StatelessWidget {
  const DialogColumn({required this.content, required this.buttons, super.key});

  final Widget content;
  final Widget buttons;

  static const double _low = 160;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final isLow =
          constraints.maxHeight <
          MediaQuery.textScalerOf(context)
              .clamp(maxScaleFactor: 1.6)
              .scale(_low);
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              primary: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [content, if (isLow) buttons],
              ),
            ),
          ),
          if (!isLow) buttons,
        ],
      );
    },
  );
}
