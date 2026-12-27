import 'package:cupertino_ui/cupertino_ui.dart'
    show
        CupertinoScrollbar,
        CupertinoSliverRefreshControl,
        RefreshIndicatorMode;
import 'package:flutter/widgets.dart';

/// The spinner of iOS that appears when a list is pulled down. It must be the
/// first sliver, and shows itself below the bars that end at [top].
class AppleRefresh extends StatelessWidget {
  const AppleRefresh({required this.onRefresh, required this.top, super.key});

  final Future<void> Function() onRefresh;
  final double top;

  @override
  Widget build(BuildContext context) => CupertinoSliverRefreshControl(
    onRefresh: onRefresh,
    builder: (context, mode, pulled, trigger, extent) =>
        mode == RefreshIndicatorMode.inactive
        ? const SizedBox.shrink()
        : Transform.translate(
            offset: Offset(0, top),
            child: CupertinoSliverRefreshControl.buildRefreshIndicator(
              context,
              mode,
              pulled,
              trigger,
              extent,
            ),
          ),
  );
}

/// The thin bar that shows on iOS while a list moves. The bars of the page push
/// it in through the insets.
class AppleScrollbar extends StatelessWidget {
  const AppleScrollbar({
    required this.controller,
    required this.child,
    super.key,
  });

  final ScrollController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      CupertinoScrollbar(controller: controller, child: child);
}
