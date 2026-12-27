import 'package:flutter/physics.dart';
import 'package:flutter/widgets.dart';

import '../foundation/motion.dart';
import '../foundation/theme.dart';

/// A number that chases a target on a spring and keeps its velocity when the
/// target changes on the way. Costs nothing at rest: the ticker stops as soon as
/// the spring has settled.
class SpringValue extends Animation<double>
    with AnimationWithParentMixin<double> {
  SpringValue({
    required TickerProvider vsync,
    required double initial,
    this.visibleDelta = 0.002,
  }) : _controller = AnimationController.unbounded(
         vsync: vsync,
         value: initial,
       ),
       _target = initial;

  final AnimationController _controller;

  /// The distance at which the spring may stop: about half a physical pixel in
  /// the unit of the value, so 0.002 for a fraction and 0.2 for logical pixels.
  final double visibleDelta;

  double _target;

  /// Where the value is going, or is.
  double get target => _target;

  double get velocity => _controller.velocity;

  @override
  Animation<double> get parent => _controller;

  @override
  double get value => _controller.value;

  /// Moves to [target], continuing with the current velocity unless another
  /// [velocity] is given, in units per second. With [jump] it is there at once.
  void animateTo(
    double target,
    SpringDescription spring, {
    double? velocity,
    bool jump = false,
  }) {
    if (jump) {
      jumpTo(target);
      return;
    }
    if (target == _target && velocity == null) {
      if (_controller.isAnimating || value == target) return;
    }
    _target = target;
    _controller.animateWith(
      SpringSimulation(
        spring,
        _controller.value,
        target,
        velocity ?? _controller.velocity,
        snapToEnd: true,
        tolerance: Tolerance(
          distance: visibleDelta,
          velocity: visibleDelta * 10,
        ),
      ),
    );
  }

  void jumpTo(double target) {
    _target = target;
    _controller.value = target;
  }

  void dispose() => _controller.dispose();
}

/// Animates one number to [value] on a spring whenever it changes.
class SpringBuilder extends StatefulWidget {
  const SpringBuilder({
    required this.value,
    required this.builder,
    this.move = FcMove.quick,
    this.visibleDelta = 0.002,
    this.from,
    this.child,
    super.key,
  });

  final double value;

  /// Where the first build starts, for something that enters. Defaults to
  /// [value].
  final double? from;

  final FcMove move;

  /// See [SpringValue.visibleDelta].
  final double visibleDelta;

  final ValueWidgetBuilder<double> builder;

  /// Passed on to [builder] unchanged, so that it is not rebuilt per frame.
  final Widget? child;

  @override
  State<SpringBuilder> createState() => _SpringBuilderState();
}

class _SpringBuilderState extends State<SpringBuilder>
    with SingleTickerProviderStateMixin {
  late final _value = SpringValue(
    vsync: this,
    initial: widget.from ?? widget.value,
    visibleDelta: widget.visibleDelta,
  );

  void _retarget() {
    final motion = context.fc.motion;
    _value.animateTo(
      widget.value,
      motion.spring(widget.move),
      jump: motion.reduced && widget.move != FcMove.fade,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _retarget();
  }

  @override
  void didUpdateWidget(SpringBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    _retarget();
  }

  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _value,
    builder: (context, child) => widget.builder(context, _value.value, child),
    child: widget.child,
  );
}
