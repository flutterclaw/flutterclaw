import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../../foundation/metrics.dart';
import '../../foundation/motion.dart';
import '../../foundation/theme.dart';
import '../../material/motion.dart';
import '../action.dart';
import '../haptics.dart';
import 'row_scope.dart';
import 'swipe_actions.dart';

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

  double get _gap => context.fc.isApple ? FcSpace.x2 : FcSpace.x1;

  List<FcAction> _side(double offset) =>
      offset > 0 ? widget.leading : widget.trailing;

  /// Of the buttons of a side. A finger asks for it with every move.
  final _buttonWidths = <List<FcAction>, double>{};

  double _buttonWidth(List<FcAction> actions) =>
      _buttonWidths[actions] ??= SwipeActions.widthOf(context, actions);

  double _reveal(List<FcAction> actions) =>
      actions.length * (_buttonWidth(actions) + _gap);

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
  void didUpdateWidget(FcSwipe oldWidget) {
    super.didUpdateWidget(oldWidget);
    _buttonWidths.clear();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _buttonWidths.clear();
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
                  ? AnimatedBuilder(
                      animation: Listenable.merge([_offset, _armed]),
                      builder: (context, _) {
                        final actions = _side(_offset.value);
                        return SwipeActions(
                          offset: _offset.value,
                          armed: _armed.value,
                          actions: actions,
                          buttonWidth: _buttonWidth(actions),
                          gap: _gap,
                          onTap: _tap,
                          // The gap between two segments is not part of the
                          // row.
                          top: !context.fc.isApple && !(outer?.first ?? true)
                              ? 2
                              : 0,
                        );
                      },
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
                child: _TouchShield(
                  isUp: _moved,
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

/// Keeps touches away from [child], like [AbsorbPointer], and nothing else: for
/// somebody who opens the row by its name it goes on being a button.
class _TouchShield extends SingleChildRenderObjectWidget {
  const _TouchShield({required this.isUp, super.child});

  final bool isUp;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderTouchShield()..isUp = isUp;

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderTouchShield renderObject,
  ) => renderObject.isUp = isUp;
}

final class _RenderTouchShield extends RenderProxyBox {
  bool isUp = false;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) => isUp
      ? size.contains(position)
      : super.hitTest(result, position: position);
}
