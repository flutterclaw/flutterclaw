import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../controls/pressable.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../quiet.dart';

/// Says that something about the chat fills up, before it is full.
@immutable
final class FcComposerGauge {
  const FcComposerGauge({
    required this.value,
    required this.label,
    required this.onTap,
    this.isHigh = false,
  }) : assert(value >= 0 && value <= 1, '0 to 1');

  final double value;

  /// One short sentence for screen readers.
  final String label;

  /// It is nearly full: the ring is heavier, and amber.
  final bool isHigh;

  /// Shows the details.
  final VoidCallback onTap;
}

/// A small ring next to the round button.
class ComposerGauge extends StatelessWidget {
  const ComposerGauge(this.gauge, {super.key});

  final FcComposerGauge gauge;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final FcComposerGauge(:value, :label, :isHigh, :onTap) = gauge;
    // Not larger than its target, or the row of buttons would grow with it.
    final size = math.min(symbolSize(context, 20), fc.target - 8);
    return Semantics(
      container: true,
      button: true,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: Pressable(
        onTap: onTap,
        builder: (context, state) => SizedBox.square(
          dimension: fc.target,
          child: Center(
            child: FocusRing(
              visible: state.focused,
              radius: size / 2,
              child: CustomPaint(
                size: Size.square(size),
                painter: _Ring(
                  value: value,
                  width: size * (isHigh ? 0.18 : 0.12),
                  color: isHigh
                      ? fc.colors.tone(FcTone.needsYou).solid
                      : fc.colors.textSecondary,
                  track: fc.colors.fill,
                  isBackwards: Directionality.of(context) == TextDirection.rtl,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Ring extends CustomPainter {
  const _Ring({
    required this.value,
    required this.width,
    required this.color,
    required this.track,
    required this.isBackwards,
  });

  final double value;
  final double width;
  final Color color;
  final Color track;
  final bool isBackwards;

  @override
  void paint(Canvas canvas, Size size) {
    final circle = (Offset.zero & size).deflate(width / 2);
    final brush = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..color = track;
    canvas.drawOval(circle, brush);
    final turn = 2 * math.pi * value * (isBackwards ? -1 : 1);
    canvas.drawArc(
      circle,
      -math.pi / 2,
      turn,
      false,
      brush
        ..color = color
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_Ring old) =>
      value != old.value ||
      width != old.width ||
      color != old.color ||
      track != old.track ||
      isBackwards != old.isBackwards;
}
