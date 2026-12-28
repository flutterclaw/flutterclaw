import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import 'app_navigator.dart';

/// What `FcPanes` shows beside a list from which nothing was chosen: a page that
/// opens by itself, or [nothing] while there is none to open.
///
/// In a window with one pane this is never built, so nothing opens there.
class StandIn extends StatefulWidget {
  const StandIn({
    required this.from,
    required this.open,
    required this.nothing,
    required this.grouped,
    super.key,
  });

  /// Where the list stands.
  final Standing from;

  /// Null shows [nothing].
  final Spot Function()? open;
  final Widget nothing;

  /// The ground until the page is there, which is one frame later.
  final bool grouped;

  @override
  State<StandIn> createState() => _StandInState();
}

class _StandInState extends State<StandIn> {
  @override
  void initState() {
    super.initState();
    _open();
  }

  @override
  void didUpdateWidget(StandIn oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.open == null) _open();
  }

  /// Not while pages are being built, which the new place changes.
  void _open() {
    if (widget.open == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.open case final open?) {
        AppNavigator.of(context).standIn(open(), from: widget.from);
      }
    });
  }

  @override
  Widget build(BuildContext context) => widget.open == null
      ? widget.nothing
      : FcPage(
          title: '',
          grouped: widget.grouped,
          child: const SizedBox.shrink(),
        );
}
