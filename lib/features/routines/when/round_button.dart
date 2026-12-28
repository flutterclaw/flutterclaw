import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

/// A day to switch on and off, in a cell of a row. A chosen one is filled and
/// bold, another one has an outline.
class RoundButton extends StatelessWidget {
  const RoundButton({
    required this.label,
    required this.name,
    required this.isChosen,
    required this.onTap,
    super.key,
  });

  /// One or two characters.
  final String label;

  /// For screen readers.
  final String name;
  final bool isChosen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      container: true,
      button: true,
      selected: isChosen,
      label: name,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        // The whole cell takes the tap, not only the circle.
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: onTap,
        child: Container(
          height: FcSpace.x12,
          // On a small phone the circles shrink before they touch.
          padding: const EdgeInsets.symmetric(horizontal: FcSpace.x1 / 2),
          alignment: Alignment.center,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: FcSpace.x5 * 2),
            child: AspectRatio(
              aspectRatio: 1,
              child: TappableSurface(
                color: isChosen ? colors.accent : colors.well,
                radius: FcSpace.x5,
                side: isChosen
                    ? BorderSide.none
                    : BorderSide(color: colors.outline),
                onTap: onTap,
                // Large letters shrink before their corners leave the circle.
                child: Padding(
                  padding: const EdgeInsets.all(FcSpace.x1),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: WholeWords(
                      label,
                      style: context.type.callout.copyWith(
                        color: isChosen ? colors.onAccent : colors.text,
                        fontWeight: isChosen ? FontWeight.w700 : null,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
