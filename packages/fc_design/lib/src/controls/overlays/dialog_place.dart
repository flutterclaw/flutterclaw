import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';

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
    return Padding(
      padding: safe + margin,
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
