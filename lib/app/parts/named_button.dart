import 'package:flutter/widgets.dart';

/// Around a button in a list whose buttons all say the same: a screen reader says
/// what this one is [about] as well.
class NamedButton extends StatelessWidget {
  const NamedButton({required this.about, required this.child, super.key});

  final String about;
  final Widget child;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Semantics(label: about, child: child),
  );
}
