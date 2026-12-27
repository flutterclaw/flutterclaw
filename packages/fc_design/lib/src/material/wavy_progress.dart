import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Easing;

import '../foundation/theme.dart';
import 'step_clock.dart';

/// The wavy bar of Material 3 Expressive.
///
/// The line is a wave while something happens and becomes flat near the start and
/// the end. A bar with a [value] only moves when the value changes: the wave stands
/// still, because such jobs are long and a traveling wave would keep the display
/// awake for all of it.
class WavyProgress extends StatefulWidget {
  const WavyProgress({
    required this.value,
    required this.color,
    required this.track,
    super.key,
  });

  /// 0 to 1, or null if unknown.
  final double? value;

  final Color color;
  final Color track;

  static const double height = 10;

  @override
  State<WavyProgress> createState() => _WavyProgressState();
}

class _WavyProgressState extends State<WavyProgress>
    with TickerProviderStateMixin {
  static const _cycleSteps = StepClock.rate * 1750 / 1000;

  late final _shown = AnimationController(
    vsync: this,
    value: widget.value ?? 0,
  );
  late final _amplitude = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 500),
  );
  final _cycle = ValueNotifier<double>(0);
  var _running = false;

  void _advance() => _cycle.value = (_cycle.value + 1 / _cycleSteps) % 1;

  void _sync({required bool animate}) {
    final value = widget.value;
    final reduced = context.fc.motion.reduced;
    final wavy = value == null || (value > 0.1 && value < 0.95);
    final amplitude = wavy && !reduced ? 1.0 : 0.0;
    if (animate && !reduced) {
      _amplitude.animateTo(amplitude, curve: Easing.standard);
    } else {
      _amplitude.value = amplitude;
    }
    if (value != null) {
      if (animate && !reduced && value > _shown.value) {
        _shown.animateTo(
          value,
          duration: const Duration(milliseconds: 300),
          curve: Easing.standard,
        );
      } else {
        _shown.value = value;
      }
    }
    // Without a value the movement is the information, so it stays with reduced
    // motion, as a flat line.
    final run = value == null && TickerMode.valuesOf(context).enabled;
    if (run == _running) return;
    _running = run;
    run
        ? StepClock.instance.add(_advance)
        : StepClock.instance.remove(_advance);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync(animate: false);
  }

  @override
  void didUpdateWidget(WavyProgress oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != oldWidget.value) _sync(animate: true);
  }

  @override
  void dispose() {
    StepClock.instance.remove(_advance);
    _cycle.dispose();
    _shown.dispose();
    _amplitude.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: const Size(double.infinity, WavyProgress.height),
    painter: _WavyPainter(
      value: widget.value == null ? null : _shown,
      cycle: _cycle,
      amplitude: _amplitude,
      color: widget.color,
      track: widget.track,
      rtl: Directionality.of(context) == TextDirection.rtl,
    ),
  );
}

class _WavyPainter extends CustomPainter {
  _WavyPainter({
    required this.value,
    required this.cycle,
    required this.amplitude,
    required this.color,
    required this.track,
    required this.rtl,
  }) : super(repaint: Listenable.merge([value, cycle, amplitude]));

  final Animation<double>? value;
  final ValueNotifier<double> cycle;
  final Animation<double> amplitude;
  final Color color;
  final Color track;
  final bool rtl;

  // Tokens of the component, in logical pixels.
  static const double _stroke = 4;
  static const double _gap = 4;
  static const double _stop = 4;
  static const double _height = 3;
  static const double _length = 40;
  static const double _lengthUnknown = 20;

  static double _edge(double time, double delay, double duration) => Easing
      .emphasizedAccelerate
      .transform(((time - delay) / duration).clamp(0.0, 1.0));

  @override
  void paint(Canvas canvas, Size size) {
    if (rtl) {
      canvas
        ..translate(size.width, 0)
        ..scale(-1, 1);
    }
    final value = this.value?.value;
    final segments = <(double, double)>[];
    if (value != null) {
      if (value > 0) segments.add((0, value));
    } else {
      final time = cycle.value * 1750;
      for (final segment in [
        (_edge(time, 900, 850), _edge(time, 650, 850)),
        (_edge(time, 250, 1000), _edge(time, 0, 1000)),
      ]) {
        if (segment.$2 - segment.$1 > 0.001) segments.add(segment);
      }
    }
    final y = size.height / 2;
    final width = size.width;
    const cap = _stroke / 2;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = track;

    // The track is what is left between the segments, minus a gap at each end.
    var from = 0.0;
    void trackTo(double end) {
      final start = from + cap;
      final stop = end - cap;
      if (stop >= start) {
        canvas.drawLine(Offset(start, y), Offset(stop, y), paint);
      }
    }

    for (final (start, end) in segments) {
      trackTo(start * width - _gap);
      from = end * width + _gap;
    }
    trackTo(width);

    paint.color = color;
    final length = value == null ? _lengthUnknown : _length;
    final height = _height * amplitude.value;
    for (final (start, end) in segments) {
      final from = start * width + cap;
      final to = math.max(from, end * width - cap);
      if (height < 0.05) {
        canvas.drawLine(Offset(from, y), Offset(to, y), paint);
        continue;
      }
      double at(double x) => y + height * math.sin(x / length * 2 * math.pi);
      final path = Path()..moveTo(from, at(from));
      for (var x = from + length / 16; x < to; x += length / 16) {
        path.lineTo(x, at(x));
      }
      path.lineTo(to, at(to));
      canvas.drawPath(path, paint);
    }
    if (value != null && value * width < width - _gap - _stop) {
      canvas.drawCircle(
        Offset(width - _stop / 2, y),
        _stop / 2,
        Paint()..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(_WavyPainter oldDelegate) =>
      color != oldDelegate.color ||
      track != oldDelegate.track ||
      rtl != oldDelegate.rtl ||
      (value == null) != (oldDelegate.value == null);
}
