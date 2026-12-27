import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/widgets.dart';

/// Everything about an orb that can change softly, so that any state can turn into
/// any other one halfway.
@immutable
final class OrbMood {
  const OrbMood({
    required this.colors,
    this.life = 0,
    this.voice = 0,
    this.glow = 0,
    this.ring = 0,
    this.failed = 0,
    this.dim = 0,
  });

  /// Light side, middle, shadow side.
  final List<Color> colors;

  /// How much it breathes, 0 to 1.
  final double life;

  /// How much it follows the voice, 0 to 1.
  final double voice;

  /// The light around it, 0 to 1.
  final double glow;

  /// The ring that asks for an answer, 0 to 1.
  final double ring;

  /// The badge of a failure, 0 to 1.
  final double failed;

  /// How flat it is, 0 to 1. What is off has no light of its own.
  final double dim;

  bool get moves => life > 0 || voice > 0;

  static OrbMood lerp(OrbMood a, OrbMood b, double t) {
    if (t <= 0) return a;
    if (t >= 1) return b;
    double mix(double a, double b) => lerpDouble(a, b, t)!;
    return OrbMood(
      colors: [
        for (var i = 0; i < 3; i++) Color.lerp(a.colors[i], b.colors[i], t)!,
      ],
      life: mix(a.life, b.life),
      voice: mix(a.voice, b.voice),
      glow: mix(a.glow, b.glow),
      ring: mix(a.ring, b.ring),
      failed: mix(a.failed, b.failed),
      dim: mix(a.dim, b.dim),
    );
  }
}

/// The mood of an orb at one moment.
@immutable
final class OrbFrame {
  const OrbFrame(this.mood, {this.seconds = 0, this.level = 0});

  final OrbMood mood;

  /// Since it began to move. Counts only while it moves, so that nothing jumps.
  final double seconds;

  /// Smoothed loudness, 0 to 1.
  final double level;

  /// Scale of the sphere: four seconds from one breath to the next, and a little
  /// more for a loud voice.
  double get scale =>
      1 +
      0.03 * mood.life * math.sin(seconds * math.pi / 2) +
      0.07 * mood.voice * level;

  /// Width of the ring in an orb of [size].
  static double ringWidth(double size) => (size * 0.055).clamp(1.5, 7);

  /// The radius of the sphere, which makes room for the ring.
  double radius(double size) =>
      size / 2 * scale - ringWidth(size) * 1.9 * mood.ring;

  static double badgeRadius(double size) => (size * 0.17).clamp(4.5, 22);

  static Offset badgeCenter(double size) {
    final inset = badgeRadius(size) * 0.92;
    return Offset(size - inset, size - inset);
  }
}

/// The sphere: three colors that blend behind glass, with a ribbon of light, a
/// shadow side and a bright edge.
///
/// Radial gradients only. They are cheap, sharp at every size and look the same on
/// every renderer; a shader would have to be loaded before the first frame.
class OrbPainter extends CustomPainter {
  OrbPainter({
    required this.frame,
    required this.onDark,
    required this.onPaint,
    super.repaint,
  });

  final OrbFrame Function() frame;

  /// Whether the page is dark, where light around the orb shows more.
  final bool onDark;

  /// Called whenever it is painted, which is how the orb knows that it can be
  /// seen.
  final VoidCallback onPaint;

  static const _white = Color(0xFFFFFFFF);
  static const _black = Color(0xFF000000);

  @override
  void paint(Canvas canvas, Size size) {
    onPaint();
    final now = frame();
    final mood = now.mood;
    final [light, middle, shade] = mood.colors;
    final center = size.center(Offset.zero);
    final r = now.radius(size.shortestSide);
    if (r <= 0) return;
    final alive = math.max(mood.life, mood.voice);
    // Three slow waves whose periods have no common multiple worth noticing.
    final t = now.seconds;
    double wave(double period, [double phase = 0]) =>
        alive * math.sin((t / period + phase) * 2 * math.pi);

    canvas
      ..save()
      ..translate(center.dx, center.dy);

    final glow = mood.glow + 0.8 * mood.voice * now.level;
    if (glow > 0.01) {
      final reach = r * (1.30 + 0.16 * mood.voice * now.level);
      canvas.drawCircle(
        Offset.zero,
        reach,
        Paint()
          ..shader = RadialGradient(
            colors: [
              middle.withValues(alpha: (onDark ? 0.42 : 0.30) * glow),
              middle.withValues(alpha: (onDark ? 0.13 : 0.09) * glow),
              middle.withValues(alpha: 0),
            ],
            stops: [r / reach * 0.94, (r / reach + 1) / 2, 1],
          ).createShader(Rect.fromCircle(center: Offset.zero, radius: reach)),
      );
    }

    final disc = Rect.fromCircle(center: Offset.zero, radius: r);
    void wash(
      Offset at,
      double radius,
      List<Color> colors, [
      List<double>? stops,
    ]) => canvas.drawCircle(
      Offset.zero,
      r,
      Paint()
        ..shader = RadialGradient(
          center: Alignment(at.dx, at.dy),
          radius: radius / 2,
          colors: colors,
          stops: stops,
        ).createShader(disc),
    );

    final own = 1 - mood.dim;
    // Lit from the top left, like everything else on the screen.
    wash(
      Offset(-0.55 + 0.12 * wave(9), -0.60 + 0.10 * wave(7, 0.3)),
      2.1,
      [light, middle, shade],
      const [0, 0.52, 0.96],
    );
    // The far color wells up from below, and the light one from the side.
    wash(
      Offset(0.66 + 0.24 * wave(11, 0.1), 0.56 + 0.26 * wave(8, 0.6)),
      1.30,
      [
        shade.withValues(alpha: own),
        shade.withValues(alpha: 0.6 * own),
        shade.withValues(alpha: 0),
      ],
      const [0, 0.42, 1],
    );
    wash(Offset(-0.86 + 0.26 * wave(13, 0.4), 0.52 + 0.34 * wave(10)), 1.10, [
      light.withValues(alpha: 0.85 * own),
      light.withValues(alpha: 0),
    ]);
    // A ribbon of light between them: a ring so large that only a part of it
    // crosses the sphere.
    wash(
      Offset(1.25 + 0.18 * wave(12, 0.2), -1.05 + 0.30 * wave(9, 0.7)),
      1.95,
      [
        _white.withValues(alpha: 0),
        _white.withValues(alpha: 0.34 * own),
        _white.withValues(alpha: 0.06 * own),
        _white.withValues(alpha: 0),
      ],
      const [0.62, 0.80, 0.90, 1],
    );
    // Turns the disc into a ball: the edge falls off into the shadow …
    final deep = Color.lerp(shade, _black, 0.5)!;
    wash(
      const Offset(-0.16, -0.20),
      1.24,
      [deep.withValues(alpha: 0), deep.withValues(alpha: 0.38 * own)],
      const [0.66, 1],
    );
    // … and light that went through it gathers on the far side, as in glass.
    wash(Offset(0.42 + 0.06 * wave(8, 0.6), 0.62 + 0.05 * wave(11)), 0.62, [
      Color.lerp(shade, _white, 0.5)!.withValues(alpha: 0.62 * own),
      Color.lerp(shade, _white, 0.5)!.withValues(alpha: 0),
    ]);
    // A soft sheen where the light comes from.
    wash(
      Offset(-0.44 + 0.05 * wave(9), -0.56),
      0.78,
      [
        _white.withValues(alpha: 0.62 * own),
        _white.withValues(alpha: 0.22 * own),
        _white.withValues(alpha: 0),
      ],
      const [0, 0.42, 1],
    );
    // The edge of the glass: bright towards the light, and a little opposite.
    final edge = (r * 0.03).clamp(0.6, 2.5);
    canvas
      ..drawCircle(
        Offset.zero,
        r - edge / 2,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = edge
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              _white.withValues(alpha: 0.55 * own),
              _white.withValues(alpha: 0.08 * own),
              _white.withValues(alpha: 0.05 * own),
              _white.withValues(alpha: 0.32 * own),
            ],
            stops: const [0.08, 0.38, 0.66, 0.94],
          ).createShader(disc),
      )
      ..restore();
  }

  @override
  bool shouldRepaint(OrbPainter oldDelegate) => true;
}

/// What a state adds on top: the ring that asks, the badge of a failure.
class OrbMarksPainter extends CustomPainter {
  OrbMarksPainter({
    required this.frame,
    required this.ring,
    required this.badge,
    required this.onBadge,
    super.repaint,
  });

  final OrbFrame Function() frame;
  final Color ring;
  final Color badge;
  final Color onBadge;

  @override
  void paint(Canvas canvas, Size size) {
    final OrbFrame(:mood) = frame();
    final side = size.shortestSide;
    if (mood.ring > 0) {
      final width = OrbFrame.ringWidth(side);
      canvas.drawCircle(
        size.center(Offset.zero),
        side / 2 - width / 2,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..color = ring.withValues(alpha: mood.ring.clamp(0, 1)),
      );
    }
    if (mood.failed <= 0) return;
    final center = OrbFrame.badgeCenter(side);
    final radius = OrbFrame.badgeRadius(side) * mood.failed;
    canvas.drawCircle(center, radius, Paint()..color = badge);
    if (radius < 4) return;
    final ink = Paint()
      ..color = onBadge
      ..strokeWidth = radius * 0.28
      ..strokeCap = StrokeCap.round;
    canvas
      ..drawLine(
        center.translate(0, -radius * 0.48),
        center.translate(0, radius * 0.06),
        ink,
      )
      ..drawCircle(center.translate(0, radius * 0.48), radius * 0.16, ink);
  }

  @override
  bool shouldRepaint(OrbMarksPainter oldDelegate) =>
      ring != oldDelegate.ring ||
      badge != oldDelegate.badge ||
      onBadge != oldDelegate.onBadge;
}

/// Leaves room for the badge, so that it needs no border in the color of whatever
/// is behind.
class OrbBadgeClipper extends CustomClipper<Path> {
  OrbBadgeClipper(this.frame, {super.reclip});

  final OrbFrame Function() frame;

  @override
  Path getClip(Size size) {
    final side = size.shortestSide;
    final failed = frame().mood.failed;
    // Larger than the orb, which breathes and glows beyond its box.
    final path = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect((Offset.zero & size).inflate(side));
    if (failed > 0) {
      path.addOval(
        Rect.fromCircle(
          center: OrbFrame.badgeCenter(side),
          radius: OrbFrame.badgeRadius(side) * 1.28 * failed,
        ),
      );
    }
    return path;
  }

  @override
  bool shouldReclip(OrbBadgeClipper oldClipper) => true;
}
