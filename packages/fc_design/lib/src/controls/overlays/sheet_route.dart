import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../app/bar_item.dart';
import '../../app/native/native_chrome.dart';
import '../../app/strings.dart';
import '../../foundation/large_text.dart';
import '../../foundation/metrics.dart';
import '../../foundation/motion.dart';
import '../../foundation/theme.dart';
import '../../material/report_size.dart';
import 'overlay.dart';
import 'sheet_extent.dart';
import 'sheet_frame.dart';
import 'sheet_scroll.dart';

/// A sheet over everything else.
class SheetRoute<T> extends PopupRoute<T> {
  SheetRoute({
    required this.builder,
    required this.title,
    required this.scrolls,
    required this.initial,
    required this.expands,
    required this.items,
    required this.motion,
    required this.surroundings,
    required this.closeLabel,
  });

  final WidgetBuilder builder;
  final String? title;
  final bool scrolls;
  final double initial;
  final bool expands;
  final List<FcBarItem> items;
  final FcMotion motion;
  final Surroundings surroundings;
  final String closeLabel;

  /// Its button or a pull is closing it, and not Back.
  bool isClosing = false;

  // The sheet itself moves on a spring. This only keeps the route alive for as
  // long as it needs, and fades when nothing may move.
  @override
  Duration get transitionDuration =>
      motion.duration(motion.reduced ? FcMove.fade : FcMove.large);

  @override
  bool get barrierDismissible => true;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => closeLabel;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => surroundings.wrap(_Sheet(this));
}

class _Sheet extends StatefulWidget {
  const _Sheet(this.route);

  final SheetRoute<Object?> route;

  @override
  State<_Sheet> createState() => _SheetState();
}

class _SheetState extends State<_Sheet> with SingleTickerProviderStateMixin {
  late final SheetExtent _extent;
  late final SheetScrollController _scroll;

  /// Of the bars of the system, which are above everything that is drawn here.
  NativeChrome? _chrome;
  ChromeShadeClaim? _shade;

  /// Of a sheet that is as high as its content.
  double? _natural;

  /// Of a sheet in the middle of a large window.
  static const double _formHeight = 680;
  static const double _formGap = FcSpace.x8;

  @override
  void initState() {
    super.initState();
    _extent = SheetExtent(
      vsync: this,
      onClose: _close,
      stretches: context.getInheritedWidgetOfExactType<FcTheme>()!.data.isApple,
    );
    _scroll = SheetScrollController(_extent);
    widget.route.animation!.addStatusListener(_onStatus);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _extent.motion = context.fc.motion;
    final media = MediaQuery.of(context);
    final chrome = context.fc.language == DesignLanguage.glass
        ? NativeChromeScope.maybeOf(context)
        : null;
    if (chrome != _chrome) {
      _shade?.release();
      _chrome = chrome;
      _shade = chrome?.claimShade(
        window: media.size,
        covered: Directionality.of(context) == TextDirection.ltr
            ? EdgeInsets.only(left: media.viewPadding.left)
            : EdgeInsets.only(right: media.viewPadding.right),
      );
    }
    _shade?.update(window: media.size, active: Visibility.of(context));
  }

  @override
  void dispose() {
    widget.route.animation?.removeStatusListener(_onStatus);
    _shade?.release();
    _scroll.dispose();
    _extent.dispose();
    super.dispose();
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.reverse) _extent.close();
  }

  Future<void> _close() async {
    widget.route.isClosing = true;
    await Navigator.maybePop(context);
    widget.route.isClosing = false;
    // The page inside may have refused.
    if (mounted && widget.route.isActive) _extent.stay();
  }

  void _place(double full, {required bool centered}) {
    final route = widget.route;
    final screen = MediaQuery.heightOf(context);
    if (!route.scrolls) {
      final natural = _natural;
      if (natural != null) _extent.place([natural], initial: 0);
      return;
    }
    if (centered) {
      _extent.place([math.min(full - _formGap, _formHeight)], initial: 0);
      return;
    }
    // Half of a page in the largest letters is little more than its title.
    final first = hasHugeText(context)
        ? full
        : math.min(full, screen * route.initial);
    _extent.place([
      first,
      if (route.expands && full - first > 40) full,
    ], initial: 0);
  }

  void _onNatural(Size size) {
    if (!mounted || size.height == _natural) return;
    setState(() => _natural = size.height);
  }

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final route = widget.route;
    final media = MediaQuery.of(context);
    final keyboard = media.viewInsets.bottom;
    // The page below stays visible above the sheet.
    final top = media.viewPadding.top + (fc.isApple ? 10 : FcSpace.x6);
    final full = math.max(120.0, media.size.height - keyboard - top);
    // A large window shows it in the middle, as iPadOS does.
    final centered =
        fc.isApple && math.min(media.size.width, media.size.height) > 600;
    _place(full, centered: centered);
    final floats = fc.isApple && (keyboard > 0 || centered);
    final beside = _shade?.room ?? EdgeInsets.zero;

    final frame = SheetFrame(
      extent: _extent,
      title: route.title,
      items: route.items,
      scrolls: route.scrolls,
      floats: floats,
      onClose: _close,
      child: MediaQuery(
        data: media.copyWith(
          viewInsets: media.viewInsets.copyWith(bottom: 0),
          padding: EdgeInsets.only(
            bottom: keyboard > 0
                ? 0
                : math.max(
                    0,
                    media.viewPadding.bottom - (fc.isApple ? FcSpace.x2 : 0),
                  ),
          ),
        ),
        child: PrimaryScrollController(
          controller: _scroll,
          automaticallyInheritForPlatforms: TargetPlatform.values.toSet(),
          child: Builder(builder: route.builder),
        ),
      ),
    );

    return Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label: route.title ?? context.strings.menu,
      child: Stack(
        fit: StackFit.expand,
        children: [
          IgnorePointer(
            child: AnimatedBuilder(
              animation: Listenable.merge([
                _extent.height,
                route.animation,
                _chrome?.spec,
              ]),
              builder: (context, _) => _dimmed(
                beside,
                fc.colors.scrim.withValues(
                  alpha:
                      fc.colors.scrim.a *
                      (fc.motion.reduced
                          ? route.animation!.value
                          : _extent.isPlaced
                          ? math.min(1, _extent.height.value / _extent.min)
                          : 0),
                ),
              ),
            ),
          ),
          Padding(
            padding: beside.copyWith(bottom: keyboard),
            child: FadeTransition(
              opacity: fc.motion.reduced
                  ? route.animation!
                  : kAlwaysCompleteAnimation,
              child: route.scrolls
                  ? _sized(frame, full + top, centered: centered)
                  : _natured(frame, full, full + top, centered: centered),
            ),
          ),
        ],
      ),
    );
  }

  /// The scrim. UIKit draws the part of it that lies over the sidebar.
  Widget _dimmed(EdgeInsets beside, Color color) {
    final shares = beside != EdgeInsets.zero && _chrome!.spec.value.hasSidebar;
    _shade?.dim(shares ? color : const Color(0x00000000));
    return Padding(
      padding: shares ? beside : EdgeInsets.zero,
      child: ColoredBox(color: color),
    );
  }

  /// How far a sheet of [height] is from its place while [shown] of it is open. In
  /// the middle of [room] it has further to go; near its place it still follows
  /// the finger.
  double _away(double height, double shown, double room, bool centered) {
    final gone = height - shown;
    if (!centered || height <= 0) return gone;
    final share = gone / height;
    return gone + math.max(0, room - height) / 2 * share * share;
  }

  /// As high as the sheet is open, and never lower than its first stop: below it
  /// the sheet slides out as a whole.
  Widget _sized(Widget frame, double room, {required bool centered}) =>
      AnimatedBuilder(
        animation: _extent.height,
        builder: (context, child) {
          final shown = _extent.height.value;
          final height = math.max(shown, _extent.min);
          return Align(
            alignment: centered ? Alignment.center : Alignment.bottomCenter,
            child: Transform.translate(
              offset: Offset(0, _away(height, shown, room, centered)),
              child: SizedBox(height: height, child: child),
            ),
          );
        },
        child: frame,
      );

  Widget _natured(
    Widget frame,
    double most,
    double room, {
    required bool centered,
  }) => AnimatedBuilder(
    animation: _extent.height,
    builder: (context, child) {
      final natural = _natural;
      return Align(
        alignment: centered ? Alignment.center : Alignment.bottomCenter,
        child: Transform.translate(
          offset: Offset(
            0,
            // Not measured yet: out of sight.
            natural == null
                ? room
                : _away(natural, _extent.height.value, room, centered),
          ),
          child: child,
        ),
      );
    },
    child: ConstrainedBox(
      constraints: BoxConstraints(maxHeight: most),
      child: ReportSize(onSize: _onNatural, child: frame),
    ),
  );
}
