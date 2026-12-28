import 'package:flutter/widgets.dart';

import '../../foundation/icons.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';

/// How many things wait. Shows nothing for 0 and "99+" above 99.
class FcBadge extends StatelessWidget {
  const FcBadge({
    required this.count,
    this.tone = FcTone.needsYou,
    this.label,
    super.key,
  });

  final int count;
  final FcTone tone;

  /// The count in words, for screen readers.
  final String? label;

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return const SizedBox.shrink();
    final fc = context.fc;
    final tone = fc.colors.tone(this.tone);
    final text = count > 99 ? '99+' : '$count';
    // A badge says how many at a glance. It grows with the text up to the size at
    // which it would push the text next to it away.
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.6);
    final height = scaler.scale(fc.isApple ? 20 : 18);
    return Semantics(
      label: label ?? text,
      excludeSemantics: true,
      child: Container(
        height: height,
        constraints: BoxConstraints(minWidth: height),
        padding: EdgeInsets.symmetric(horizontal: height * 0.3),
        decoration: ShapeDecoration(
          color: tone.solid,
          shape: const StadiumBorder(),
        ),
        child: Center(
          widthFactor: 1,
          child: Text(
            text,
            textScaler: scaler,
            maxLines: 1,
            style: fc.type.caption.copyWith(
              color: tone.onSolid,
              fontWeight: FontWeight.w600,
              letterSpacing: 0,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    );
  }
}

/// A state in one word, with a symbol or a dot in its color.
class FcStatus extends StatelessWidget {
  const FcStatus({
    required this.tone,
    required this.label,
    this.icon,
    this.textAlign,
    super.key,
  });

  final FcTone tone;
  final String label;

  /// Null shows a dot.
  final FcIcon? icon;

  /// For more than one line, as large text makes them.
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final tone = fc.colors.tone(this.tone);
    final style = fc.type.footnote;
    final height = MediaQuery.textScalerOf(context).scale(style.fontSize!);
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        // In the middle of the first line.
        SizedBox(
          height: height * style.height!,
          child: Center(
            widthFactor: 1,
            child: icon == null
                ? SizedBox.square(
                    dimension: height * 0.62,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        // The solid colors are made for white on them, and are
                        // dull on a dark page.
                        color: fc.colors.isDark ? tone.ink : tone.solid,
                        shape: BoxShape.circle,
                      ),
                    ),
                  )
                : FcIconView(icon!, size: height * 1.2, color: tone.ink),
          ),
        ),
        Flexible(
          child: WholeWords(
            label,
            textAlign: textAlign,
            // Or the mark would stand at the edge, far from centered lines.
            textWidthBasis: TextWidthBasis.longestLine,
            style: style.copyWith(color: fc.colors.textSecondary),
          ),
        ),
      ],
    );
  }
}
