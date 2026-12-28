import 'dart:async';
import 'dart:math' as math;

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

/// The mark of the app: an orb that is born, spreads the wings of the mascot, takes
/// one breath and rests. From then on it costs nothing.
///
/// With reduced motion it is there at once.
class WingedOrb extends StatefulWidget {
  const WingedOrb({
    required this.hue,
    required this.size,
    this.emoji,
    this.hasWings = true,
    this.state = OrbState.idle,
    super.key,
  });

  final AgentHue hue;

  /// Diameter of the orb. The wings reach [reach] times as far.
  final double size;
  final String? emoji;

  /// Folds and unfolds them.
  final bool hasWings;

  /// Once it has taken its first breath.
  final OrbState state;

  /// Width with wings, in diameters of the orb.
  static const double reach = 2.9;

  /// How far the wings go up from the middle of the orb, in its diameters.
  static const double rise = 0.8;

  @override
  State<WingedOrb> createState() => _WingedOrbState();
}

class _WingedOrbState extends State<WingedOrb> with TickerProviderStateMixin {
  late final SpringValue _birth = SpringValue(vsync: this, initial: 0);
  late final SpringValue _wings = SpringValue(vsync: this, initial: 0);
  Timer? _next;
  bool _isBreathing = true;
  bool _hasBegun = false;

  /// One breath, and the time it takes to be born.
  static const Duration _firstBreath = Duration(seconds: 5);

  /// The orb is there before it spreads its wings.
  static const Duration _beforeWings = Duration(milliseconds: 320);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_hasBegun) return;
    _hasBegun = true;
    final motion = context.fc.motion;
    if (motion.reduced) {
      _birth.jumpTo(1);
      _wings.jumpTo(widget.hasWings ? 1 : 0);
      _isBreathing = false;
      return;
    }
    _birth.animateTo(1, motion.spring(FcMove.large));
    _next = Timer(_beforeWings, () {
      _spread();
      _next = Timer(_firstBreath, () => setState(() => _isBreathing = false));
    });
  }

  void _spread() => _wings.animateTo(
    widget.hasWings ? 1 : 0,
    _spring,
    jump: context.fc.motion.reduced,
  );

  /// Slower than anything else in the app, and with one small overshoot, like
  /// wings that settle.
  static final SpringDescription _spring =
      SpringDescription.withDurationAndBounce(
        duration: const Duration(milliseconds: 1100),
        bounce: 0.28,
      );

  @override
  void didUpdateWidget(WingedOrb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.hasWings != oldWidget.hasWings) _spread();
  }

  @override
  void dispose() {
    _next?.cancel();
    _birth.dispose();
    _wings.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return ExcludeSemantics(
      child: AnimatedBuilder(
        animation: _birth,
        builder: (context, orb) => Opacity(
          opacity: _birth.value.clamp(0, 1),
          child: Transform.scale(scale: 0.4 + 0.6 * _birth.value, child: orb),
        ),
        child: RepaintBoundary(
          child: CustomPaint(
            painter: _Wings(
              open: _wings,
              azure: colors.hue(AgentHue.cobalt).orb.first,
              violet: colors.hue(AgentHue.wing).orb[1],
              magenta: colors.hue(AgentHue.wing).orb.last,
              onDark: colors.isDark,
            ),
            child: AgentOrb(
              hue: widget.hue,
              size: widget.size,
              emoji: widget.emoji,
              state: _isBreathing && widget.state == OrbState.idle
                  ? OrbState.working
                  : widget.state,
            ),
          ),
        ),
      ),
    );
  }
}

/// Feathers of light, azure at the shoulder and magenta at the tips.
class _Wings extends CustomPainter {
  _Wings({
    required this.open,
    required this.azure,
    required this.violet,
    required this.magenta,
    required this.onDark,
  }) : super(repaint: open);

  /// 0 is folded behind the orb, 1 is spread.
  final Animation<double> open;
  final Color azure;
  final Color violet;
  final Color magenta;
  final bool onDark;

  /// How the feathers of each row lie when the wing is open, from the top. The
  /// angle is in degrees above the horizon, the length in radii of the orb.
  static const _rows = [
    _Row(
      width: 0.46,
      feathers: [
        (39, 2.34),
        (29, 2.58),
        (19, 2.62),
        (9, 2.50),
        (-2, 2.28),
        (-14, 1.98),
        (-27, 1.66),
      ],
    ),
    _Row(
      width: 0.42,
      feathers: [(33, 1.86), (20, 1.96), (7, 1.86), (-7, 1.68), (-23, 1.44)],
    ),
    _Row(width: 0.38, feathers: [(26, 1.46), (9, 1.46), (-10, 1.30)]),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final spread = open.value;
    if (spread <= 0.01) return;
    final r = size.shortestSide / 2;
    canvas
      ..save()
      ..translate(size.width / 2, size.height / 2);
    // A picture is the same in every language: it does not mirror.
    for (final side in const [-1.0, 1.0]) {
      canvas
        ..save()
        ..scale(side, 1);
      for (final (depth, row) in _rows.indexed) {
        _paintRow(canvas, r, spread, row, depth: depth);
      }
      canvas.restore();
    }
    canvas.restore();
  }

  void _paintRow(
    Canvas canvas,
    double r,
    double spread,
    _Row row, {
    required int depth,
  }) {
    final feathers = row.feathers;
    for (final (index, (angle, length)) in feathers.reversed.indexed) {
      // The upper ones have the longer way and arrive last.
      final delay = 0.16 * index / feathers.length;
      final own = ((spread - delay) / (1 - delay)).clamp(0.0, 1.2);
      if (own <= 0) continue;
      final reach = r * length * (0.4 + 0.6 * own);
      final w = r * row.width * (0.55 + 0.45 * own);
      final shape = _feather(reach, w);
      final area = Rect.fromLTRB(0, -w * 1.2, reach, w * 1.2);
      final shown = own.clamp(0.0, 1.0);
      final tip = Color.lerp(violet, magenta, 1 - 0.42 * depth)!;
      final fill = Paint()
        ..shader = LinearGradient(
          colors: [
            Color.lerp(azure, violet, 0.35)!.withValues(alpha: 0.95 * shown),
            azure.withValues(alpha: 0.92 * shown),
            Color.lerp(azure, violet, 0.55)!.withValues(alpha: 0.86 * shown),
            tip.withValues(alpha: (onDark ? 0.86 : 0.78) * shown),
          ],
          stops: const [0.18, 0.46, 0.72, 1],
        ).createShader(area);
      // Each feather lies in the shade of the one above it.
      final shade = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            violet.withValues(alpha: 0.42 * shown),
            violet.withValues(alpha: 0),
          ],
          stops: const [0.28, 0.62],
        ).createShader(area);
      final edge = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = (r * 0.018).clamp(0.6, 2)
        ..shader = LinearGradient(
          colors: [
            magenta.withValues(alpha: 0),
            Color.lerp(azure, magenta, 0.75)!.withValues(alpha: 0.85 * shown),
          ],
          stops: const [0.35, 0.95],
        ).createShader(area);
      canvas
        ..save()
        // The shoulder lies behind the orb, a little above its middle.
        ..translate(r * 0.38, -r * 0.02)
        ..rotate(-math.pi / 180 * (-66 + (angle + 66) * own))
        ..drawPath(shape, fill)
        ..drawPath(shape, shade)
        ..drawPath(shape, edge)
        ..restore();
    }
  }

  /// Along the x axis, bent upward: straight on top, round below, with a tip
  /// that is almost a point.
  static Path _feather(double reach, double w) => Path()
    ..moveTo(0, 0)
    ..cubicTo(
      reach * 0.30,
      w * 0.02,
      reach * 0.66,
      w * 0.06, //
      reach * 0.95,
      -w * 0.40,
    )
    ..cubicTo(
      reach * 0.99,
      -w * 0.46,
      reach * 1.02,
      -w * 0.34, //
      reach * 1.0,
      -w * 0.20,
    )
    ..cubicTo(
      reach * 0.93,
      w * 0.36,
      reach * 0.74,
      w * 0.72, //
      reach * 0.52,
      w * 0.72,
    )
    ..cubicTo(reach * 0.30, w * 0.72, reach * 0.12, w * 0.42, 0, 0)
    ..close();

  @override
  bool shouldRepaint(_Wings old) =>
      old.onDark != onDark || old.azure != azure || old.open != open;
}

final class _Row {
  const _Row({required this.width, required this.feathers});

  /// Of a feather, in radii of the orb.
  final double width;
  final List<(double, double)> feathers;
}
