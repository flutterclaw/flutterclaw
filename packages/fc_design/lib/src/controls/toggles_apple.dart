import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../foundation/motion.dart';
import '../foundation/theme.dart';
import '../material/motion.dart';
import 'apple_colors.dart';
import 'pressable.dart';

/// The switch of iOS 26: a wide capsule in a track of 63 by 28.
///
/// Drawn by Flutter because it scrolls inside of lists. The handle can be dragged,
/// and grows while it is touched.
class AppleSwitch extends StatefulWidget {
  const AppleSwitch({
    required this.value,
    required this.onChanged,
    this.focusNode,
    super.key,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final FocusNode? focusNode;

  static const size = Size(63, 28);

  @override
  State<AppleSwitch> createState() => _AppleSwitchState();
}

class _AppleSwitchState extends State<AppleSwitch>
    with TickerProviderStateMixin {
  static const double _travel = 22;
  static const _spring = SpringDescription(
    mass: 1,
    stiffness: 452,
    damping: 44.8,
  );

  late final _position = SpringValue(
    vsync: this,
    initial: widget.value ? 1 : 0,
  );
  late final _grown = SpringValue(vsync: this, initial: 0);
  var _focused = false;

  @override
  void didUpdateWidget(AppleSwitch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != oldWidget.value) _settle();
    if (widget.onChanged == null) _touch(false);
  }

  void _settle([double velocity = 0]) => _position.animateTo(
    widget.value ? 1 : 0,
    _spring,
    velocity: velocity,
    jump: context.fc.motion.reduced,
  );

  void _touch(bool down) => _grown.animateTo(
    down ? 1 : 0,
    context.fc.motion.spring(FcMove.quick),
    jump: context.fc.motion.reduced,
  );

  void _toggle() => widget.onChanged?.call(!widget.value);

  double _along(double dx) =>
      Directionality.of(context) == TextDirection.rtl ? -dx : dx;

  void _dragUpdate(DragUpdateDetails details) => _position.jumpTo(
    (_position.value + _along(details.primaryDelta!) / _travel).clamp(0, 1),
  );

  void _dragEnd(DragEndDetails details) {
    _touch(false);
    final velocity = _along(details.primaryVelocity!) / _travel;
    // A flick decides by its direction, a slow drag by where it ends.
    final on = velocity.abs() > 12 ? velocity > 0 : _position.value >= 0.5;
    if (on != widget.value) {
      _toggle();
      // The owner may refuse. Settle at whatever it decided.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _settle(velocity);
      });
    } else {
      _settle(velocity);
    }
  }

  @override
  void dispose() {
    _position.dispose();
    _grown.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final enabled = widget.onChanged != null;
    return Semantics(
      container: true,
      toggled: widget.value,
      enabled: enabled,
      onTap: enabled ? _toggle : null,
      child: FocusableActionDetector(
        enabled: enabled,
        focusNode: widget.focusNode,
        mouseCursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) => _toggle(),
          ),
        },
        onShowFocusHighlight: (value) => setState(() => _focused = value),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTapDown: enabled ? (_) => _touch(true) : null,
          onTapUp: enabled ? (_) => _touch(false) : null,
          onTapCancel: enabled ? () => _touch(false) : null,
          onTap: enabled ? _toggle : null,
          onHorizontalDragStart: enabled ? (_) => _touch(true) : null,
          onHorizontalDragUpdate: enabled ? _dragUpdate : null,
          onHorizontalDragEnd: enabled ? _dragEnd : null,
          onHorizontalDragCancel: enabled ? () => _touch(false) : null,
          child: SizedBox(
            width: AppleSwitch.size.width,
            height: context.fc.target,
            child: Center(
              child: FocusRing(
                visible: _focused,
                radius: 100,
                child: CustomPaint(
                  size: AppleSwitch.size,
                  painter: _SwitchPainter(
                    position: _position,
                    grown: _grown,
                    on: colors.switchOn,
                    off: colors.switchOff,
                    thumb: colors.thumb,
                    shadow: colors.shadow,
                    rtl: Directionality.of(context) == TextDirection.rtl,
                    marks: MediaQuery.onOffSwitchLabelsOf(context),
                    opacity: enabled ? 1 : 0.4,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SwitchPainter extends CustomPainter {
  _SwitchPainter({
    required this.position,
    required this.grown,
    required this.on,
    required this.off,
    required this.thumb,
    required this.shadow,
    required this.rtl,
    required this.marks,
    required this.opacity,
  }) : super(repaint: Listenable.merge([position, grown]));

  final Animation<double> position;
  final Animation<double> grown;
  final Color on;
  final Color off;
  final Color thumb;
  final Color shadow;
  final bool rtl;

  /// The accessibility setting "On/Off Labels".
  final bool marks;
  final double opacity;

  Color _fade(Color color) => color.withValues(alpha: color.a * opacity);

  @override
  void paint(Canvas canvas, Size size) {
    final t = position.value.clamp(0.0, 1.0);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Offset.zero & size,
        Radius.circular(size.height / 2),
      ),
      Paint()..color = _fade(Color.lerp(off, on, t)!),
    );
    if (marks) {
      // I at the start, O at the end. The handle covers the one that does not
      // apply.
      final ink = Paint()
        ..color = _fade(thumb)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5;
      final start = Offset(rtl ? 50 : 13, 14);
      final end = Offset(rtl ? 13 : 50, 14);
      if (t > 0.5) {
        canvas.drawLine(start.translate(0, -5), start.translate(0, 5), ink);
      } else {
        canvas.drawCircle(end, 5, ink);
      }
    }
    final along = rtl ? 1 - position.value : position.value;
    final handle = Rect.fromLTWH(
      2 + 22 * along,
      2,
      37,
      24,
    ).inflate(2.5 * grown.value);
    final shape = RRect.fromRectAndRadius(
      handle,
      Radius.circular(handle.height / 2),
    );
    if (grown.value > 0.01) {
      canvas.drawRRect(
        shape.shift(const Offset(0, 1)),
        Paint()
          ..color = shadow.withValues(alpha: shadow.a * grown.value)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
      );
    }
    canvas.drawRRect(shape, Paint()..color = _fade(thumb));
  }

  @override
  bool shouldRepaint(_SwitchPainter oldDelegate) =>
      on != oldDelegate.on ||
      off != oldDelegate.off ||
      rtl != oldDelegate.rtl ||
      marks != oldDelegate.marks ||
      opacity != oldDelegate.opacity;
}

/// The circle with which iOS marks what is chosen.
class AppleCheckbox extends StatelessWidget {
  const AppleCheckbox({required this.value, required this.onToggle, super.key});

  final bool? value;
  final VoidCallback? onToggle;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    checked: value ?? false,
    mixed: value == null ? true : null,
    enabled: onToggle != null,
    onTap: onToggle,
    child: Pressable(
      onTap: onToggle,
      builder: (context, state) => SizedBox.square(
        dimension: context.fc.target,
        child: Center(
          child: FocusRing(
            visible: state.focused,
            radius: 100,
            child: Opacity(
              opacity: state.pressed ? 0.6 : 1,
              child: CheckCircle(value: value, enabled: onToggle != null),
            ),
          ),
        ),
      ),
    ),
  );
}

/// The mark of [AppleCheckbox] without its behavior, for rows that are the target
/// themselves.
class CheckCircle extends StatelessWidget {
  const CheckCircle({required this.value, this.enabled = true, super.key});

  final bool? value;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final on = value ?? true;
    return SpringBuilder(
      value: on ? 1 : 0,
      builder: (context, t, _) => CustomPaint(
        size: const Size.square(23),
        painter: _CheckPainter(
          t: t,
          dash: value == null,
          fill: enabled ? fc.colors.accent : fc.colors.textTertiary,
          ink: enabled ? fc.colors.onAccent : fc.colors.card,
          line: fc.colors.outline.withValues(alpha: enabled ? 1 : 0.5),
        ),
      ),
    );
  }
}

class _CheckPainter extends CustomPainter {
  const _CheckPainter({
    required this.t,
    required this.dash,
    required this.fill,
    required this.ink,
    required this.line,
  });

  /// 0 empty, 1 chosen.
  final double t;
  final bool dash;
  final Color fill;
  final Color ink;
  final Color line;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2;
    final shown = t.clamp(0.0, 1.0);
    canvas.drawCircle(
      center,
      radius - 0.75,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = line.withValues(alpha: line.a * (1 - shown)),
    );
    if (shown == 0) return;
    canvas.drawCircle(
      center,
      radius * (0.7 + 0.3 * t),
      Paint()..color = fill.withValues(alpha: fill.a * math.min(1, shown * 2)),
    );
    final mark = Path();
    if (dash) {
      mark
        ..moveTo(size.width * 0.30, center.dy)
        ..lineTo(size.width * 0.70, center.dy);
    } else {
      mark
        ..moveTo(size.width * 0.29, size.height * 0.52)
        ..lineTo(size.width * 0.44, size.height * 0.67)
        ..lineTo(size.width * 0.72, size.height * 0.35);
    }
    canvas.drawPath(
      mark,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = ink.withValues(alpha: ink.a * shown),
    );
  }

  @override
  bool shouldRepaint(_CheckPainter oldDelegate) =>
      t != oldDelegate.t ||
      dash != oldDelegate.dash ||
      fill != oldDelegate.fill ||
      ink != oldDelegate.ink ||
      line != oldDelegate.line;
}
