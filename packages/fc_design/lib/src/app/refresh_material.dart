import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show RefreshIndicator;

/// Pull to refresh on Android, below the bar that ends at [top].
class MaterialRefresh extends StatelessWidget {
  const MaterialRefresh({
    required this.onRefresh,
    required this.top,
    required this.child,
    super.key,
  });

  final Future<void> Function() onRefresh;
  final double top;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      RefreshIndicator(onRefresh: onRefresh, edgeOffset: top, child: child);
}
