import 'package:flutter/widgets.dart';

/// Gives a control its name, so that a screen reader says both in one breath.
class Labeled extends StatelessWidget {
  const Labeled({required this.label, required this.child, super.key});

  /// Null leaves the control as it is.
  final String? label;

  final Widget child;

  @override
  Widget build(BuildContext context) => label == null
      ? child
      : MergeSemantics(
          child: Semantics(label: label, child: child),
        );
}
