import 'package:flutter/widgets.dart';

import '../../foundation/theme.dart';

/// Lets a message that has just been added rise into its place, once.
class Entrance extends StatefulWidget {
  const Entrance({required this.play, required this.child, super.key});

  /// Asked once, when the message is built for the first time.
  final bool Function() play;
  final Widget child;

  @override
  State<Entrance> createState() => _EntranceState();
}

class _EntranceState extends State<Entrance>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller != null) return;
    final motion = context.fc.motion;
    final play = widget.play() && !motion.reduced;
    _controller = AnimationController(
      vsync: this,
      value: play ? 0 : 1,
      duration: const Duration(milliseconds: 250),
    );
    if (play) _controller!.forward();
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: _controller!.drive(CurveTween(curve: Curves.easeOut)),
    child: _Rise(
      animation: _controller!.drive(CurveTween(curve: Curves.easeOutCubic)),
      child: widget.child,
    ),
  );
}

class _Rise extends AnimatedWidget {
  const _Rise({required Animation<double> animation, required this.child})
    : super(listenable: animation);

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final value = (listenable as Animation<double>).value;
    return Transform.translate(
      offset: Offset(0, 8 * (1 - value)),
      child: child,
    );
  }
}
