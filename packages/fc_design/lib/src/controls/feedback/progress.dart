import 'package:flutter/widgets.dart';

import '../../foundation/theme.dart';
import '../../material/step_clock.dart';
import '../../material/wavy_progress.dart';

/// How far something is, as a bar over the available width.
class FcProgress extends StatelessWidget {
  const FcProgress({this.value, this.label, this.color, super.key})
    : assert(value == null || (value >= 0 && value <= 1), '0 to 1');

  /// 0 to 1, or null if unknown.
  final double? value;

  /// What is being done, for screen readers.
  final String? label;

  /// Defaults to the accent.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final color = this.color ?? fc.colors.accent;
    return Semantics(
      label: label,
      value: value == null ? null : '${(value! * 100).round()}%',
      child: RepaintBoundary(
        child: fc.isApple
            ? _AppleBar(value: value, color: color, track: fc.colors.fill)
            : WavyProgress(
                value: value,
                color: color,
                // Only the accent has a container that fits. Next to the color of
                // an agent that of a wallpaper would be a second one.
                track: this.color == null
                    ? fc.colors.accentContainer
                    : fc.colors.fill,
              ),
      ),
    );
  }
}

/// A capsule of 6 points. Without a value a part of it wanders.
class _AppleBar extends StatefulWidget {
  const _AppleBar({
    required this.value,
    required this.color,
    required this.track,
  });

  final double? value;
  final Color color;
  final Color track;

  @override
  State<_AppleBar> createState() => _AppleBarState();
}

class _AppleBarState extends State<_AppleBar>
    with SingleTickerProviderStateMixin {
  late final _shown = AnimationController(
    vsync: this,
    value: widget.value ?? 0,
  );
  final _phase = ValueNotifier<double>(0);
  var _running = false;

  // One way in 1.6 seconds.
  void _wander() => _phase.value = (_phase.value + 1 / 38) % 1;

  void _sync() {
    final run = widget.value == null && TickerMode.valuesOf(context).enabled;
    if (run == _running) return;
    _running = run;
    run ? StepClock.instance.add(_wander) : StepClock.instance.remove(_wander);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(_AppleBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
    final value = widget.value;
    if (value == null || value == oldWidget.value) return;
    final motion = context.fc.motion;
    if (motion.reduced || value < _shown.value) {
      _shown.value = value;
    } else {
      _shown.animateTo(
        value,
        duration: const Duration(milliseconds: 250),
        curve: motion.curve,
      );
    }
  }

  @override
  void dispose() {
    StepClock.instance.remove(_wander);
    _phase.dispose();
    _shown.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: const Size(double.infinity, 6),
    painter: _AppleBarPainter(
      value: widget.value == null ? null : _shown,
      phase: _phase,
      color: widget.color,
      track: widget.track,
      rtl: Directionality.of(context) == TextDirection.rtl,
    ),
  );
}

class _AppleBarPainter extends CustomPainter {
  _AppleBarPainter({
    required this.value,
    required this.phase,
    required this.color,
    required this.track,
    required this.rtl,
  }) : super(repaint: value ?? phase);

  final Animation<double>? value;
  final ValueNotifier<double> phase;
  final Color color;
  final Color track;
  final bool rtl;

  @override
  void paint(Canvas canvas, Size size) {
    if (rtl) {
      canvas
        ..translate(size.width, 0)
        ..scale(-1, 1);
    }
    final bar = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(size.height / 2),
    );
    canvas
      ..drawRRect(bar, Paint()..color = track)
      ..clipRRect(bar);
    final value = this.value?.value;
    final start = value == null ? (phase.value * 1.4 - 0.4) * size.width : 0.0;
    final width = (value ?? 0.4) * size.width;
    if (width <= 0) return;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(
          start,
          0,
          // Never less than a dot, so that the start can be seen.
          width < size.height ? size.height : width,
          size.height,
        ),
        Radius.circular(size.height / 2),
      ),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_AppleBarPainter oldDelegate) =>
      color != oldDelegate.color ||
      track != oldDelegate.track ||
      rtl != oldDelegate.rtl ||
      (value == null) != (oldDelegate.value == null);
}
