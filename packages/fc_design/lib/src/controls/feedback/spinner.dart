import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show LoadingIndicator;

import '../../foundation/theme.dart';
import '../../material/step_clock.dart';

/// Something takes a moment and nobody knows how long. Use it when a wait is
/// longer than about a second; for whole pages prefer `FcSkeleton`.
class FcSpinner extends StatelessWidget {
  const FcSpinner({this.size = 20, this.color, this.label, super.key});

  final double size;

  /// Defaults to the color of the surrounding icons.
  final Color? color;

  /// What is going on, for screen readers.
  final String? label;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final color = this.color ?? IconTheme.of(context).color ?? fc.colors.text;
    // The morphing shape turns and changes at the same time, which is too much
    // for someone who asked for less motion.
    final child = fc.isApple || fc.motion.reduced
        ? _Steps(color: color, slow: fc.motion.reduced, spokes: fc.isApple)
        // The shape fills 38 of the 48 units of its box.
        : OverflowBox(
            maxWidth: size * 48 / 38,
            maxHeight: size * 48 / 38,
            child: LoadingIndicator(
              color: color,
              constraints: BoxConstraints.tight(Size.square(size * 48 / 38)),
            ),
          );
    return Semantics(
      label: label,
      child: RepaintBoundary(
        child: SizedBox.square(dimension: size, child: child),
      ),
    );
  }
}

/// Goes around in eight steps, as on iOS. Steps cost eight frames per second where
/// a smooth turn would cost 120.
class _Steps extends StatefulWidget {
  const _Steps({required this.color, required this.slow, required this.spokes});

  final Color color;

  /// Two steps per second.
  final bool slow;

  /// Eight spokes of which the darkest moves, otherwise a part of a ring.
  final bool spokes;

  @override
  State<_Steps> createState() => _StepsState();
}

class _StepsState extends State<_Steps> {
  final _step = ValueNotifier(0);
  var _running = false;
  var _every = 3;

  void _advance() => _step.value = (_step.value + 1) % 8;

  void _sync() {
    final run = TickerMode.valuesOf(context).enabled;
    final every = widget.slow ? 12 : 3;
    if (run == _running && every == _every) return;
    _running = run;
    _every = every;
    run
        ? StepClock.instance.add(_advance, every: every)
        : StepClock.instance.remove(_advance);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(_Steps oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void dispose() {
    StepClock.instance.remove(_advance);
    _step.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: widget.spokes
        ? _SpokesPainter(_step, widget.color)
        : _ArcPainter(_step, widget.color),
  );
}

class _SpokesPainter extends CustomPainter {
  _SpokesPainter(this.step, this.color) : super(repaint: step);

  final ValueNotifier<int> step;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = size.shortestSide / 2;
    final width = radius * 0.22;
    final paint = Paint()
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round;
    canvas.translate(size.width / 2, size.height / 2);
    for (var i = 0; i < 8; i++) {
      final age = (step.value - i) % 8;
      final opacity = math.max(0.18, 1 - age * 0.14);
      final direction = Offset.fromDirection((i / 4 - 0.5) * math.pi);
      canvas.drawLine(
        direction * (radius * 0.5),
        direction * (radius - width / 2),
        paint..color = color.withValues(alpha: color.a * opacity),
      );
    }
  }

  @override
  bool shouldRepaint(_SpokesPainter oldDelegate) => color != oldDelegate.color;
}

/// The ring of Material, standing still between two steps.
class _ArcPainter extends CustomPainter {
  _ArcPainter(this.step, this.color) : super(repaint: step);

  final ValueNotifier<int> step;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.shortestSide * 0.12;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = width
      ..color = color.withValues(alpha: color.a * 0.24);
    final ring = (Offset.zero & size).deflate(width / 2);
    canvas
      ..drawOval(ring, paint)
      ..drawArc(
        ring,
        (step.value / 4 - 0.5) * math.pi,
        math.pi / 2,
        false,
        paint..color = color,
      );
  }

  @override
  bool shouldRepaint(_ArcPainter oldDelegate) => color != oldDelegate.color;
}
