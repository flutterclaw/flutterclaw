import 'package:flutter/widgets.dart';

/// Says when the page is off the screen. Its child is taken apart before it.
class ShownView extends StatefulWidget {
  const ShownView({required this.onGone, required this.child, super.key});

  final VoidCallback onGone;
  final Widget child;

  @override
  State<ShownView> createState() => _ShownViewState();
}

class _ShownViewState extends State<ShownView> {
  @override
  void dispose() {
    widget.onGone();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
