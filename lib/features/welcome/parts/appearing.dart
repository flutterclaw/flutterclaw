import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

/// Lets the parts of a page appear one after the other, once.
class Appearing extends StatefulWidget {
  const Appearing({required this.index, required this.child, super.key});

  /// Position in the order of appearance.
  final int index;
  final Widget child;

  @override
  State<Appearing> createState() => _AppearingState();
}

class _AppearingState extends State<Appearing>
    with SingleTickerProviderStateMixin {
  static const _step = Duration(milliseconds: 70);
  static const _rise = Duration(milliseconds: 420);

  late final _time = AnimationController(
    vsync: this,
    duration: _step * widget.index + _rise,
  );
  late final Animation<double> _shown = CurvedAnimation(
    parent: _time,
    curve: Interval(
      (_step * widget.index).inMicroseconds / _time.duration!.inMicroseconds,
      1,
      curve: Curves.easeOutCubic,
    ),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_time.status != AnimationStatus.dismissed) return;
    context.fc.motion.reduced ? _time.value = 1 : _time.forward();
  }

  @override
  void dispose() {
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: _shown,
    child: AnimatedBuilder(
      animation: _shown,
      builder: (context, child) => Transform.translate(
        offset: Offset(0, FcSpace.x5 * (1 - _shown.value)),
        child: child,
      ),
      child: widget.child,
    ),
  );
}
