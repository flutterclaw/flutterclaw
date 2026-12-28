import 'package:flutter/widgets.dart';

import '../../app/strings.dart';
import '../../controls/tappable.dart';
import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';
import '../strings.dart';

/// Brings the reader back to the end, and says how much waits there.
class JumpButton extends StatelessWidget {
  const JumpButton({
    required this.shown,
    required this.unseen,
    required this.onPressed,
    super.key,
  });

  final bool shown;
  final int unseen;
  final VoidCallback onPressed;

  static const _size = 40.0;

  /// What it covers at the end of the list, with a gap.
  static const double room = _size + FcSpace.x2;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final colors = fc.colors;
    final motion = fc.motion;
    final label = unseen > 0
        ? context.chatStrings.newMessages(unseen)
        : context.strings.toLatest;
    final tint = AgentTint.of(context);
    final waiting = unseen > 0;
    // On Android a raised surface cannot be told from a card below it.
    final (ground, ink) = waiting
        ? (tint.solid, tint.onSolid)
        : fc.isApple
        ? (colors.raised, colors.text)
        : (tint.container, tint.onContainer);
    final large = MediaQuery.textScalerOf(context).scale(10) > 13;
    final button = Semantics(
      container: true,
      button: true,
      label: label,
      onTap: onPressed,
      excludeSemantics: true,
      child: MinTarget(
        child: DecoratedBox(
          decoration: ShapeDecoration(
            shape: const StadiumBorder(),
            shadows: [
              BoxShadow(
                color: colors.shadow,
                blurRadius: FcSpace.x4,
                offset: const Offset(0, FcSpace.x1),
              ),
            ],
          ),
          child: TappableSurface(
            color: ground,
            radius: _size / 2,
            side: fc.isApple && !waiting ? hairline(context) : BorderSide.none,
            onTap: onPressed,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minWidth: _size,
                minHeight: _size,
              ),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: waiting ? FcSpace.x3 : 0,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  spacing: FcSpace.x1,
                  children: [
                    FcIconView(FcIcon.toLatest, size: 20, color: ink),
                    if (waiting)
                      WholeWords(
                        // Many large words would cover what is being read.
                        large ? '$unseen' : label,
                        style: context.type.footnote.copyWith(
                          color: ink,
                          fontWeight: context.type.headline.fontWeight,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return IgnorePointer(
      ignoring: !shown,
      child: ExcludeSemantics(
        excluding: !shown,
        child: ExcludeFocus(
          excluding: !shown,
          child: AnimatedOpacity(
            opacity: shown ? 1 : 0,
            duration: const Duration(milliseconds: 180),
            child: AnimatedScale(
              scale: shown || motion.reduced ? 1 : 0.7,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutBack,
              child: button,
            ),
          ),
        ),
      ),
    );
  }
}
