import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'capture_page.dart';
import 'capture_show.dart';

/// Wraps the app so that the camera page lies above every page, sheet and
/// dialog. It ends the camera when the user leaves the app or goes back.
class CameraStageHost extends StatefulWidget {
  const CameraStageHost({
    required this.controller,
    required this.child,
    super.key,
  });

  final StageController controller;
  final Widget child;

  @override
  State<CameraStageHost> createState() => _CameraStageHostState();
}

class _CameraStageHostState extends State<CameraStageHost>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    // Added before the router below adds its own, so back reaches it first.
    WidgetsBinding.instance.addObserver(this);
    widget.controller.attach();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.detach();
    super.dispose();
  }

  @override
  Future<bool> didPopRoute() async {
    final show = widget.controller.current;
    if (show == null) return false;
    show.onStop();
    return true;
  }

  // The swipe of Android 14 does not come through didPopRoute when a page
  // below follows it with its own animation. Buttons still do.
  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) =>
      !backEvent.isButtonEvent && widget.controller.current != null;

  @override
  void handleCommitBackGesture() => widget.controller.current?.onStop();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // A question of the system only makes the app inactive; hidden means the
    // user is elsewhere and does not see what the camera does.
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      widget.controller.current?.onStop();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, child) {
      final show = widget.controller.current;
      return Stack(
        fit: StackFit.expand,
        children: [
          ExcludeFocus(
            excluding: show != null,
            child: ExcludeSemantics(excluding: show != null, child: child),
          ),
          if (show != null)
            FcBarePage(
              child: CapturePage(key: ObjectKey(show), show: show),
            ),
        ],
      );
    },
    child: widget.child,
  );
}
