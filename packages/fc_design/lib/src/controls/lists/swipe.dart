import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/motion.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../../material/motion.dart';
import '../action.dart';
import '../haptics.dart';
import 'row_scope.dart';

/// Actions behind a row, uncovered by swiping it.
///
/// A short swipe leaves the buttons standing, a long one runs the first action of
/// that side. Screen readers offer the actions by name, and a row without a menu
/// shows them on a long press.
class FcSwipe extends StatefulWidget {
  const FcSwipe({
    required this.child,
    this.leading = const [],
    this.trailing = const [],
    super.key,
  });

  /// `FcRow`, one of its relatives, or `FcPlainRow`.
  final Widget child;

  /// Uncovered by swiping towards the end of the line. The first one also runs on
  /// a full swipe and is the outermost.
  final List<FcAction> leading;

  /// Uncovered by swiping towards the start of the line. The first one also runs
  /// on a full swipe and is the outermost.
  final List<FcAction> trailing;

  @override
  State<FcSwipe> createState() => _FcSwipeState();
}

class _FcSwipeState extends State<FcSwipe> with TickerProviderStateMixin {
  /// How far the row has moved towards the end of the line.
  late final _offset = SpringValue(vsync: this, initial: 0, visibleDelta: 0.25);

  /// 1 while the first action fills the whole space and letting go runs it.
  late final _armed = SpringValue(vsync: this, initial: 0);

  /// Where the finger wants the row to be.
  double _wanted = 0;

  /// The row is on its way out; nothing may change its mind.
  var _committing = false;
  var _moved = false;
  ValueNotifier<bool>? _scrolling;

  static const double _button = 74;

  double get _gap => context.fc.isApple ? FcSpace.x2 : FcSpace.x1;

  List<FcAction> _side(double offset) =>
      offset > 0 ? widget.leading : widget.trailing;

  double _reveal(List<FcAction> actions) => actions.length * (_button + _gap);

  double get _width => context.size!.width;

  /// Letting go beyond this runs the first action.
  double _threshold(List<FcAction> actions) =>
      math.min(math.max(_reveal(actions) + 60, _width * 0.55), _width - 40);

  double _towardsEnd(double dx) =>
      Directionality.of(context) == TextDirection.rtl ? -dx : dx;

  @override
  void initState() {
    super.initState();
    _offset.addListener(_onOffset);
  }

  void _onOffset() {
    final moved = _offset.value != 0;
    if (moved != _moved) setState(() => _moved = moved);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scrolling = Scrollable.maybeOf(context)?.position.isScrollingNotifier;
    if (scrolling == _scrolling) return;
    _scrolling?.removeListener(_onScroll);
    _scrolling = scrolling?..addListener(_onScroll);
  }

  void _onScroll() {
    if (_scrolling!.value && _moved && !_committing) _close();
  }

  @override
  void dispose() {
    _scrolling?.removeListener(_onScroll);
    _offset.dispose();
    _armed.dispose();
    super.dispose();
  }

  void _start(DragStartDetails _) {
    if (_committing) return;
    _wanted = _offset.value;
    _offset.jumpTo(_offset.value);
  }

  void _update(DragUpdateDetails details) {
    if (_committing) return;
    _wanted += _towardsEnd(details.primaryDelta!);
    final actions = _side(_wanted);
    if (actions.isEmpty) {
      // Nothing there: gives way a little and says so.
      _offset.jumpTo(_wanted.sign * _rubber(_wanted.abs()));
      _arm(false);
      return;
    }
    final first = actions.first;
    final can = first.onSelected != null;
    final limit = _reveal(actions);
    final distance = _wanted.abs();
    _offset.jumpTo(
      can || distance <= limit
          ? _wanted.clamp(-_width, _width)
          : _wanted.sign * (limit + _rubber(distance - limit)),
    );
    _arm(can && distance > _threshold(actions));
  }

  /// The resistance of a scroll view at its end.
  double _rubber(double distance) =>
      (1 - 1 / (distance * 0.55 / _width + 1)) * _width * 0.4;

  void _arm(bool armed) {
    if (armed == (_armed.target == 1)) return;
    FcHaptics.threshold();
    final motion = context.fc.motion;
    _armed.animateTo(
      armed ? 1 : 0,
      motion.spring(FcMove.regular),
      jump: motion.reduced,
    );
  }

  void _end(DragEndDetails details) {
    if (_committing) return;
    final velocity = _towardsEnd(details.primaryVelocity!);
    final offset = _offset.value;
    final actions = _side(offset);
    if (actions.isEmpty || offset == 0) {
      _close(velocity);
      return;
    }
    if (_armed.target == 1) {
      _commit(actions.first, velocity);
      return;
    }
    // Where it would come to rest by itself decides, not where it is.
    final landing = offset + velocity * 0.18;
    final reveal = _reveal(actions);
    if (landing * offset > 0 && landing.abs() > reveal * 0.5) {
      _settle(offset.sign * reveal, velocity);
    } else {
      _close(velocity);
    }
  }

  void _settle(double target, double velocity) {
    final motion = context.fc.motion;
    _offset.animateTo(
      target,
      motion.spring(FcMove.regular),
      velocity: velocity,
      jump: motion.reduced,
    );
  }

  void _close([double velocity = 0]) {
    final motion = context.fc.motion;
    _armed.animateTo(0, motion.spring(FcMove.regular), jump: motion.reduced);
    _settle(0, velocity);
  }

  void _commit(FcAction action, double velocity) {
    _committing = true;
    final target = _offset.value.sign * _width;
    final motion = context.fc.motion;
    if (motion.reduced) {
      _offset.jumpTo(target);
      _finish(action);
      return;
    }
    // Critically damped: it must not come back into view.
    _offset.animateTo(
      target,
      SpringDescription.withDampingRatio(mass: 1, stiffness: 420),
      velocity: velocity,
    );
    void check() {
      if (_offset.value.abs() < _width - 2) return;
      _offset.removeListener(check);
      _finish(action);
    }

    _offset.addListener(check);
  }

  void _finish(FcAction action) {
    action.onSelected?.call();
    // The owner has usually removed the row by the next frame. If not, the action
    // left it in the list and it comes back.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _committing = false;
      if (mounted) _close();
    });
    SchedulerBinding.instance.scheduleFrame();
  }

  void _tap(FcAction action) {
    _close();
    action.onSelected?.call();
  }

  @override
  Widget build(BuildContext context) {
    final outer = RowScope.of(context);
    final hasActions = widget.leading.isNotEmpty || widget.trailing.isNotEmpty;
    // The tree keeps its shape in all states, or the row would lose its own.
    return TapRegion(
      enabled: _moved,
      consumeOutsideTaps: true,
      onTapOutside: (_) {
        if (!_committing) _close();
      },
      child: GestureDetector(
        excludeFromSemantics: true,
        onHorizontalDragStart: hasActions ? _start : null,
        onHorizontalDragUpdate: hasActions ? _update : null,
        onHorizontalDragEnd: hasActions ? _end : null,
        onHorizontalDragCancel: hasActions ? _close : null,
        child: Stack(
          children: [
            Positioned.fill(
              child: _moved
                  ? ExcludeSemantics(
                      child: AnimatedBuilder(
                        animation: Listenable.merge([_offset, _armed]),
                        builder: (context, _) => _Actions(
                          offset: _offset.value,
                          armed: _armed.value,
                          actions: _side(_offset.value),
                          gap: _gap,
                          onTap: _tap,
                          // The gap between two segments is not part of the row.
                          top: !context.fc.isApple && !(outer?.first ?? true)
                              ? 2
                              : 0,
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            AnimatedBuilder(
              animation: _offset,
              builder: (context, child) => Transform.translate(
                offset: Offset(_towardsEnd(_offset.value), 0),
                transformHitTests: true,
                child: child,
              ),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                // While it is open a tap on the row closes it and does nothing
                // else.
                onTap: _moved ? _close : null,
                child: AbsorbPointer(
                  absorbing: _moved,
                  child: RowScope(
                    first: outer?.first,
                    last: outer?.last,
                    detached: _moved,
                    swipe: [...widget.leading, ...widget.trailing],
                    child: widget.child,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The buttons in the space that the row has left.
class _Actions extends StatelessWidget {
  const _Actions({
    required this.offset,
    required this.armed,
    required this.actions,
    required this.gap,
    required this.onTap,
    required this.top,
  });

  final double offset;
  final double armed;
  final List<FcAction> actions;
  final double gap;
  final ValueChanged<FcAction> onTap;
  final double top;

  @override
  Widget build(BuildContext context) {
    if (actions.isEmpty) return const SizedBox.shrink();
    final leading = offset > 0;
    final space = offset.abs();
    final count = actions.length;
    // All of them share the space until the first one takes it over.
    final share = math.max<double>(0, space / count - gap);
    final all = math.max<double>(0, space - gap);
    final first = share + (all - share) * armed.clamp(0.0, 1.0);
    final others = count == 1
        ? 0.0
        : math.max<double>(0, (space - first - gap) / (count - 1) - gap);
    final buttons = [
      for (final (index, action) in actions.indexed)
        SizedBox(
          width: index == 0 ? first : others,
          child: _ActionButton(
            action: action,
            index: index,
            leading: leading,
            onTap: () => onTap(action),
          ),
        ),
    ];
    return Padding(
      padding: EdgeInsets.only(top: top),
      child: Align(
        alignment: leading
            ? AlignmentDirectional.centerStart
            : AlignmentDirectional.centerEnd,
        child: SizedBox(
          width: space,
          child: OverflowBox(
            alignment: leading
                ? AlignmentDirectional.centerStart
                : AlignmentDirectional.centerEnd,
            maxWidth: double.infinity,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // The first one is at the edge, on both sides.
                for (final button in leading ? buttons : buttons.reversed) ...[
                  if (!leading) SizedBox(width: gap),
                  button,
                  if (leading) SizedBox(width: gap),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.action,
    required this.index,
    required this.leading,
    required this.onTap,
  });

  final FcAction action;
  final int index;
  final bool leading;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final (fill, ink) = _colors(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: action.enabled ? onTap : null,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          if (width < 1) return const SizedBox.shrink();
          final height = constraints.maxHeight;
          final radius = math.min(
            fc.isApple ? fc.shape.group : fc.shape.card,
            math.min(width, height) / 2,
          );
          // Appears once there is room for it.
          final shown = ((width - 24) / 36).clamp(0.0, 1.0);
          final icon = action.icon;
          final tall =
              icon != null &&
              height >= MediaQuery.textScalerOf(context).scale(34) + 22;
          return DecoratedBox(
            decoration: ShapeDecoration(
              color: fill,
              shape: fc.shape.rounded(radius),
            ),
            child: Opacity(
              opacity: shown,
              child: OverflowBox(
                maxWidth: math.max(width, _FcSwipeState._button),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  spacing: 2,
                  children: [
                    if (icon != null)
                      FcIconView(icon, size: 22, color: ink, fill: 1),
                    if (icon == null || tall)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Text(
                          action.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: fc.type.caption.copyWith(
                            color: ink,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  (Color, Color) _colors(BuildContext context) {
    final colors = context.colors;
    final tone = action.destructive ? FcTone.danger : action.tone;
    if (tone != null && tone != FcTone.neutral) {
      final set = colors.tone(tone);
      return (set.solid, set.onSolid);
    }
    if (tone == null && index == 0) return (colors.accent, colors.onAccent);
    return (colors.outline, colors.page);
  }
}
