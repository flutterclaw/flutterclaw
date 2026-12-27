import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../foundation/motion.dart';
import '../foundation/theme.dart';
import '../material/motion.dart';
import 'apple_colors.dart';

/// The slider of iOS 26: a track of 6 points and a capsule. A drag may start
/// anywhere and moves the handle by the distance of the finger.
class AppleSlider extends StatefulWidget {
  const AppleSlider({
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.words,
    required this.onChanged,
    required this.onChangeEnd,
    super.key,
  });

  final double value;
  final double min;
  final double max;
  final int? divisions;
  final String Function(double value) words;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;

  static const thumb = Size(37, 24);

  @override
  State<AppleSlider> createState() => _AppleSliderState();
}

class _AppleSliderState extends State<AppleSlider>
    with SingleTickerProviderStateMixin {
  late final _grown = SpringValue(vsync: this, initial: 0);

  /// Where the finger is, from 0 to 1, without the snapping to steps.
  double? _drag;
  var _focused = false;

  double get _range => widget.max - widget.min;

  double get _share => (widget.value - widget.min) / _range;

  double _snap(double share) {
    final clamped = share.clamp(0.0, 1.0);
    final steps = widget.divisions;
    final snapped = steps == null ? clamped : (clamped * steps).round() / steps;
    return widget.min + snapped * _range;
  }

  void _touch(bool down) => _grown.animateTo(
    down ? 1 : 0,
    context.fc.motion.spring(FcMove.quick),
    jump: context.fc.motion.reduced,
  );

  void _start(DragStartDetails _) {
    _drag = _share;
    _touch(true);
  }

  void _update(DragUpdateDetails details) {
    final width = context.size!.width - AppleSlider.thumb.width;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final delta = details.primaryDelta! / width;
    _drag = (_drag ?? _share) + (rtl ? -delta : delta);
    widget.onChanged!(_snap(_drag!));
  }

  void _end() {
    _touch(false);
    if (_drag == null) return;
    _drag = null;
    widget.onChangeEnd?.call(widget.value);
  }

  /// One step with the keyboard or a screen reader: a tenth of the range, or one
  /// division.
  double _stepped(int direction) =>
      _snap(_share + direction / (widget.divisions ?? 10));

  void _move(int direction) {
    final next = _stepped(direction);
    if (next == widget.value) return;
    widget.onChanged!(next);
    widget.onChangeEnd?.call(next);
  }

  @override
  void dispose() {
    _grown.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final enabled = widget.onChanged != null;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final up = _stepped(1);
    final down = _stepped(-1);
    return Semantics(
      container: true,
      slider: true,
      enabled: enabled,
      value: widget.words(widget.value),
      increasedValue: widget.words(up),
      decreasedValue: widget.words(down),
      onIncrease: enabled && up != widget.value ? () => _move(1) : null,
      onDecrease: enabled && down != widget.value ? () => _move(-1) : null,
      child: FocusableActionDetector(
        enabled: enabled,
        shortcuts: {
          const SingleActivator(LogicalKeyboardKey.arrowRight): _StepIntent(
            rtl ? -1 : 1,
          ),
          const SingleActivator(LogicalKeyboardKey.arrowLeft): _StepIntent(
            rtl ? 1 : -1,
          ),
          const SingleActivator(LogicalKeyboardKey.arrowUp): const _StepIntent(
            1,
          ),
          const SingleActivator(LogicalKeyboardKey.arrowDown):
              const _StepIntent(-1),
        },
        actions: {
          _StepIntent: CallbackAction<_StepIntent>(
            onInvoke: (intent) => _move(intent.direction),
          ),
        },
        onShowFocusHighlight: (value) => setState(() => _focused = value),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onHorizontalDragStart: enabled ? _start : null,
          onHorizontalDragUpdate: enabled ? _update : null,
          onHorizontalDragEnd: enabled ? (_) => _end() : null,
          onHorizontalDragCancel: enabled ? _end : null,
          child: CustomPaint(
            size: Size(double.infinity, fc.target),
            painter: _SliderPainter(
              share: _share,
              grown: _grown,
              divisions: widget.divisions,
              active: enabled ? fc.colors.accent : fc.colors.textTertiary,
              track: fc.colors.switchOff.withValues(alpha: 0.2),
              thumb: fc.colors.thumb,
              shadow: fc.colors.shadow,
              ring: _focused ? fc.colors.accent : null,
              rtl: rtl,
            ),
          ),
        ),
      ),
    );
  }
}

class _StepIntent extends Intent {
  const _StepIntent(this.direction);

  final int direction;
}

class _SliderPainter extends CustomPainter {
  _SliderPainter({
    required this.share,
    required this.grown,
    required this.divisions,
    required this.active,
    required this.track,
    required this.thumb,
    required this.shadow,
    required this.ring,
    required this.rtl,
  }) : super(repaint: grown);

  final double share;
  final Animation<double> grown;
  final int? divisions;
  final Color active;
  final Color track;
  final Color thumb;
  final Color shadow;
  final Color? ring;
  final bool rtl;

  @override
  void paint(Canvas canvas, Size size) {
    if (rtl) {
      canvas
        ..translate(size.width, 0)
        ..scale(-1, 1);
    }
    const handle = AppleSlider.thumb;
    final y = size.height / 2;
    final x = handle.width / 2 + share * (size.width - handle.width);
    RRect bar(double from, double to) =>
        RRect.fromLTRBR(from, y - 3, to, y + 3, const Radius.circular(3));
    canvas
      ..drawRRect(bar(0, size.width), Paint()..color = track)
      ..drawRRect(bar(0, x), Paint()..color = active);
    final steps = divisions;
    if (steps != null && steps <= 12) {
      for (var i = 0; i <= steps; i++) {
        final at = handle.width / 2 + i / steps * (size.width - handle.width);
        if (at < x) continue;
        canvas.drawCircle(Offset(at, y + 9), 1.5, Paint()..color = track);
      }
    }
    final shape = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(x, y),
        width: handle.width,
        height: handle.height,
      ).inflate(2.5 * grown.value),
      const Radius.circular(100),
    );
    canvas
      ..drawRRect(
        shape.shift(const Offset(0, 1.5)),
        Paint()
          ..color = shadow
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
      )
      ..drawRRect(shape, Paint()..color = thumb);
    if (ring case final ring?) {
      canvas.drawRRect(
        shape.inflate(1.5),
        Paint()
          ..color = ring
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3,
      );
    }
  }

  @override
  bool shouldRepaint(_SliderPainter oldDelegate) =>
      share != oldDelegate.share ||
      active != oldDelegate.active ||
      track != oldDelegate.track ||
      ring != oldDelegate.ring ||
      rtl != oldDelegate.rtl ||
      divisions != oldDelegate.divisions;
}
