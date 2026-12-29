import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../foundation/motion.dart';
import '../foundation/theme.dart';

/// Keeps something at the top of the window while the user goes from page to
/// page, such as a call that goes on: below what the system has there, above the
/// bars of the pages.
///
/// The pages find the room it takes in their `MediaQuery`.
class FcTopStrip extends StatefulWidget {
  const FcTopStrip({
    required this.child,
    this.strip,
    this.height = 0,
    super.key,
  });

  /// Null while there is nothing, or a page shows the same in large.
  final Widget? strip;

  /// Of the [strip], and what all pages keep free for it. It can stay while there
  /// is no strip, so that the pages behind the one that shows it do not move.
  final double height;

  /// The pages.
  final Widget child;

  @override
  State<FcTopStrip> createState() => _FcTopStripState();
}

class _FcTopStripState extends State<FcTopStrip> {
  /// Whether somebody sees the pages take the room back.
  bool _isSeen = false;

  @override
  void didUpdateWidget(FcTopStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.height == oldWidget.height) return;
    _isSeen = oldWidget.strip != null && widget.height == 0;
  }

  @override
  Widget build(BuildContext context) {
    final motion = context.fc.motion;
    final media = MediaQuery.of(context);
    return TweenAnimationBuilder(
      tween: Tween<double>(end: widget.height),
      duration: _isSeen ? motion.duration(FcMove.regular) : Duration.zero,
      curve: Curves.easeInOut,
      builder: (context, room, child) => Stack(
        fit: StackFit.expand,
        children: [
          TopRoom(
            height: room,
            child: MediaQuery(
              data: media.copyWith(
                padding: _under(media.padding, room),
                viewPadding: _under(media.viewPadding, room),
              ),
              child: child!,
            ),
          ),
          // The bars of iOS move a moment after the page.
          AnimatedPositioned(
            duration: motion.duration(FcMove.regular),
            curve: Curves.easeInOut,
            top: media.padding.top,
            left: media.padding.left,
            right: media.padding.right,
            child: AnimatedSwitcher(
              duration: motion.duration(FcMove.fade),
              child: widget.strip ?? const SizedBox.shrink(),
            ),
          ),
        ],
      ),
      child: widget.child,
    );
  }
}

EdgeInsets _under(EdgeInsets insets, double room) =>
    insets.copyWith(top: math.max(0, insets.top + room));

/// What a [FcTopStrip] takes of the window at the moment.
class TopRoom extends InheritedWidget {
  const TopRoom({required this.height, required super.child, super.key});

  final double height;

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TopRoom>()?.height ?? 0;

  @override
  bool updateShouldNotify(TopRoom oldWidget) => height != oldWidget.height;
}

/// For the page that shows in large what is in the strip. It lies over the whole
/// window and keeps no room for it.
class FcOverTopStrip extends StatelessWidget {
  const FcOverTopStrip({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final room = TopRoom.of(context);
    return TopRoom(
      height: 0,
      child: MediaQuery(
        data: media.copyWith(
          padding: _under(media.padding, -room),
          viewPadding: _under(media.viewPadding, -room),
        ),
        child: child,
      ),
    );
  }
}
