import 'package:flutter/widgets.dart';

import '../app/strings.dart';
import '../foundation/icons.dart';
import '../foundation/metrics.dart';
import '../foundation/theme.dart';
import '../foundation/whole_words.dart';
import 'chip.dart';
import 'pressable.dart';

/// A capsule of 32 points.
class AppleChip extends StatelessWidget {
  const AppleChip(this.chip, {super.key});

  final FcChip chip;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final FcChip(:onTap, :onRemove, :icon, :leading, :selected) = chip;
    final tone = chip.tone == null ? null : fc.colors.tone(chip.tone!);
    final (fill, ink) = switch (tone) {
      _ when selected => (
        fc.colors.accentContainer,
        fc.colors.onAccentContainer,
      ),
      final tone? => (tone.container, tone.onContainer),
      null => (fc.colors.fill, fc.colors.text),
    };
    final style = fc.type.callout.copyWith(
      color: ink,
      fontWeight: FontWeight.w500,
    );
    final symbol = MediaQuery.textScalerOf(context).scale(16);

    final body = Pressable(
      onTap: onTap,
      builder: (context, state) => ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: fc.target,
          minWidth: onTap == null ? 0 : fc.target,
        ),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: FocusRing(
            visible: state.focused,
            radius: 100,
            child: DecoratedBox(
              decoration: ShapeDecoration(
                color: state.pressed
                    ? Color.alphaBlend(fc.colors.pressed, fill)
                    : fill,
                shape: const StadiumBorder(),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 32),
                child: Padding(
                  padding: EdgeInsetsDirectional.only(
                    start: leading != null && !chip.isChecked
                        ? FcSpace.x1
                        : icon != null || chip.isChecked
                        ? 10
                        : FcSpace.x3,
                    end: onRemove == null ? FcSpace.x3 : 34,
                    top: FcSpace.x1,
                    bottom: FcSpace.x1,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 6,
                    children: [
                      if (chip.isChecked)
                        FcIconView(FcIcon.check, size: symbol, color: ink),
                      if (leading != null)
                        leading
                      else if (icon != null)
                        FcIconView(icon, size: symbol, color: ink),
                      Flexible(
                        child: WholeWords(
                          chip.label,
                          style: style,
                          maxLines: 1,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final labeled = Semantics(
      container: true,
      button: onTap != null ? true : null,
      selected: selected ? true : null,
      onTap: onTap,
      child: body,
    );
    if (onRemove == null) return labeled;
    return Stack(
      alignment: AlignmentDirectional.centerEnd,
      children: [
        labeled,
        // Over the end of the capsule, so that its target can be larger than the
        // space the symbol takes.
        Semantics(
          container: true,
          button: true,
          label: '${context.strings.remove}, ${chip.label}',
          onTap: onRemove,
          child: Pressable(
            onTap: onRemove,
            builder: (context, state) => SizedBox(
              width: 36,
              height: fc.target,
              child: Center(
                child: FocusRing(
                  visible: state.focused,
                  radius: FcSpace.x2,
                  child: Opacity(
                    opacity: state.pressed ? 0.4 : 0.7,
                    child: FcIconView(FcIcon.close, size: 13, color: ink),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
