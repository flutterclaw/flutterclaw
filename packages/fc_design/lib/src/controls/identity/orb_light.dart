import 'package:flutter/widgets.dart';

import '../../foundation/palette.dart';
import '../../foundation/theme.dart';

/// The light that the orb in [child] throws on the page around it, in the three
/// colors of [hue]. For the one large orb of a page.
///
/// It reaches beyond the orb without taking space, and what comes later on the
/// page is painted over it. It stands still, and is so faint that all roles of
/// text can be read on it. There is none with increased contrast, and none where
/// bars are opaque, which would cut it off.
class FcOrbLight extends StatelessWidget {
  const FcOrbLight({
    required this.hue,
    required this.child,
    this.reach = 280,
    super.key,
  });

  final AgentHue hue;

  /// From the middle of the orb.
  final double reach;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    if (colors.highContrast || context.fc.language != DesignLanguage.glass) {
      return child;
    }
    return CustomPaint(
      painter: _LightPainter(
        colors.hue(hue),
        reach: reach,
        isDark: colors.isDark,
      ),
      child: child,
    );
  }
}

class _LightPainter extends CustomPainter {
  _LightPainter(this.colors, {required this.reach, required this.isDark});

  final HueColors colors;
  final double reach;
  final bool isDark;

  /// How much is left on the way out. A straight line would end in a visible ring.
  static const _fall = [1.0, 0.78, 0.46, 0.2, 0.05, 0.0];
  static const _stops = [0.0, 0.2, 0.42, 0.64, 0.84, 1.0];

  @override
  void paint(Canvas canvas, Size size) {
    final middle = size.center(Offset.zero);
    void light(Color color, double strength, Offset from, double share) {
      final area = Rect.fromCircle(
        center: middle + from * reach,
        radius: reach * share,
      );
      canvas.drawCircle(
        area.center,
        area.width / 2,
        Paint()
          ..shader = RadialGradient(
            colors: [
              for (final left in _fall)
                color.withValues(alpha: strength * left),
            ],
            stops: _stops,
          ).createShader(area),
      );
    }

    final [bright, own, shade] = colors.orb;
    light(colors.container, isDark ? 0.55 : 0.9, Offset.zero, 1);
    light(bright, isDark ? 0.2 : 0.26, const Offset(-0.3, -0.16), 0.72);
    light(shade, isDark ? 0.22 : 0.18, const Offset(0.32, 0.06), 0.7);
    light(own, isDark ? 0.16 : 0.14, const Offset(0.04, -0.3), 0.66);
  }

  @override
  bool shouldRepaint(_LightPainter old) =>
      old.colors != colors || old.reach != reach || old.isDark != isDark;
}
