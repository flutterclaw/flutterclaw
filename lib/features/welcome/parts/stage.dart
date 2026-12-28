import 'dart:math' as math;

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/parts/winged_orb.dart';

/// The page of the first start: one orb, which stays while what is said below it
/// changes. In wide windows they stand next to each other.
class Stage extends StatelessWidget {
  const Stage({
    required this.orb,
    required this.child,
    required this.share,
    required this.light,
    this.actions,
    this.onBack,
    this.backLabel,
    this.backIcon = FcIcon.back,
    super.key,
  });

  final WingedOrb Function(double size) orb;

  /// Fades from one to the next when its key is another one.
  final Widget child;

  /// How much of the height belongs to the orb when there is no room beside it.
  /// Less with large text, which needs the room more.
  final double share;

  /// Of the light behind the orb.
  final AgentHue light;

  /// Buttons that stay at the bottom while [child] scrolls.
  final Widget? actions;
  final VoidCallback? onBack;
  final String? backLabel;
  final FcIcon backIcon;

  static const double _smallestOrb = 72;
  static const double _largestOrb = 196;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final media = MediaQuery.of(context);
    final keyboard = media.viewInsets.bottom;
    final padding = media.padding;
    // Buttons with the largest text would leave no room for anything else, so
    // they scroll with it.
    final textScale = media.textScaler.scale(1);
    final isHuge = textScale > 2;
    final share =
        this.share *
        switch (textScale) {
          > 2 => 0.5,
          > 1.5 => 0.72,
          _ => 1,
        };
    final fixed = isHuge ? null : actions;
    return FcBarePage(
      grouped: true,
      child: LayoutBuilder(
        builder: (context, window) {
          final isWide =
              window.maxWidth > window.maxHeight * 1.2 && window.maxWidth > 700;
          final height = window.maxHeight - padding.top;
          final artShare = isWide ? 1.0 : share;
          final artHeight = height * artShare;
          final width = isWide ? window.maxWidth * 0.46 : window.maxWidth;
          double sizeIn(double width) => math
              .min(artHeight * 0.56, width / (WingedOrb.reach + 0.25))
              .clamp(_smallestOrb, _largestOrb);
          var mark = orb(sizeIn(width));
          // Not so wide that the way back lies on the wings.
          if (onBack != null &&
              !isWide &&
              mark.hasWings &&
              artHeight / 2 - mark.size * WingedOrb.rise <
                  FcSpace.x1 + fc.target) {
            mark = orb(sizeIn(width - 2 * (FcSpace.x2 + fc.target)));
          }
          final art = _Art(height: height, share: artShare, child: mark);
          final content = AnimatedSwitcher(
            duration: fc.motion.duration(FcMove.fade),
            layoutBuilder: (current, previous) => Stack(
              alignment: Alignment.topCenter,
              children: [...previous, ?current],
            ),
            child: child,
          );
          final margin = EdgeInsets.symmetric(
            horizontal: FcWidth.of(context).margin,
          );
          Widget inColumn(Widget child) => Align(
            alignment: Alignment.topCenter,
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: _column),
              child: Padding(padding: margin, child: child),
            ),
          );
          final column = isHuge && actions != null
              ? Column(
                  children: [
                    inColumn(content),
                    const SizedBox(height: FcSpace.x6),
                    inColumn(actions!),
                  ],
                )
              : inColumn(content);
          final bottom = math.max(padding.bottom, keyboard);
          final scroll = SingleChildScrollView(
            padding: EdgeInsets.only(
              top: padding.top,
              bottom: fixed == null ? bottom + FcSpace.x4 : FcSpace.x4,
            ),
            child: isWide
                ? ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight:
                          height -
                          bottom -
                          (fixed == null ? FcSpace.x4 : _actionsRoom),
                    ),
                    child: Center(child: column),
                  )
                : Column(children: [art, column]),
          );
          final main = Column(
            children: [
              Expanded(
                child: _Fading(
                  // The clock, and the way back unless that is on the other side.
                  covered:
                      padding.top +
                      (onBack == null || isWide ? 0 : FcSpace.x1 + fc.target),
                  hasButtons: fixed != null,
                  child: scroll,
                ),
              ),
              if (fixed case final actions?)
                FcNoticeInset(
                  child: Padding(
                    padding: EdgeInsets.only(
                      top: FcSpace.x2,
                      bottom: bottom + FcSpace.x3,
                    ),
                    child: inColumn(actions),
                  ),
                ),
            ],
          );
          return Stack(
            children: [
              Positioned.fill(
                child: _Light(light, isWide: isWide, share: share),
              ),
              Positioned.fill(
                child: isWide
                    ? Row(
                        children: [
                          SizedBox(
                            width: width,
                            child: Center(child: art),
                          ),
                          Expanded(child: main),
                        ],
                      )
                    : main,
              ),
              if (onBack != null)
                PositionedDirectional(
                  top: padding.top + FcSpace.x1,
                  start: FcSpace.x2,
                  child: FcIconButton(
                    icon: backIcon,
                    label: backLabel ?? context.strings.back,
                    kind: fc.isApple
                        ? FcButtonKind.secondary
                        : FcButtonKind.plain,
                    tint: quietTint(fc.colors),
                    onPressed: onBack,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  static const double _column = 440;
  static const double _actionsRoom = 120;
}

/// Room for the orb: a [share] of the [height], which grows and shrinks on a
/// spring.
///
/// Not so the height itself. Android starts the app in a window without any, and
/// everything below the orb would fall from the top of the first screen.
class _Art extends StatelessWidget {
  const _Art({required this.height, required this.share, required this.child});

  final double height;
  final double share;
  final Widget child;

  @override
  Widget build(BuildContext context) => SpringBuilder(
    value: share,
    move: FcMove.large,
    visibleDelta: 0.0002,
    builder: (context, share, child) =>
        SizedBox(height: math.max(0, height * share), child: child),
    child: Center(child: child),
  );
}

/// What scrolls below the clock and the buttons fades out instead of being cut.
class _Fading extends StatefulWidget {
  const _Fading({
    required this.covered,
    required this.hasButtons,
    required this.child,
  });

  /// How far from the top nothing of [child] shows once it has moved.
  final double covered;

  /// At the bottom.
  final bool hasButtons;
  final Widget child;

  @override
  State<_Fading> createState() => _FadingState();
}

class _FadingState extends State<_Fading> {
  var _isScrolled = false;

  bool _onScroll(Notification note) {
    final metrics = switch (note) {
      ScrollNotification(depth: 0, :final metrics) => metrics,
      // The content is another one, and shorter.
      ScrollMetricsNotification(depth: 0, :final metrics) => metrics,
      _ => null,
    };
    final isScrolled = (metrics?.extentBefore ?? 0) > 0.5;
    if (metrics != null && isScrolled != _isScrolled) {
      setState(() => _isScrolled = isScrolled);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final page = context.colors.groupedPage;
    Widget fade(double height, List<Color> colors) => DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: colors,
        ),
      ),
      child: SizedBox(height: height, width: double.infinity),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        NotificationListener<Notification>(
          onNotification: _onScroll,
          child: widget.child,
        ),
        Align(
          alignment: Alignment.topCenter,
          child: IgnorePointer(
            child: AnimatedOpacity(
              // Nothing lies over the orb until it moves.
              opacity: _isScrolled ? 1 : 0,
              duration: context.fc.motion.duration(FcMove.fade),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ColoredBox(
                    color: page,
                    child: SizedBox(
                      height: widget.covered,
                      width: double.infinity,
                    ),
                  ),
                  fade(FcSpace.x4, [page, page.withValues(alpha: 0)]),
                ],
              ),
            ),
          ),
        ),
        if (widget.hasButtons)
          Align(
            alignment: Alignment.bottomCenter,
            child: IgnorePointer(
              child: fade(FcSpace.x8, [page.withValues(alpha: 0), page]),
            ),
          ),
      ],
    );
  }
}

/// A light from the orb that ends before the words begin.
class _Light extends StatelessWidget {
  const _Light(this.hue, {required this.isWide, required this.share});

  final AgentHue hue;
  final bool isWide;
  final double share;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final page = colors.groupedPage;
    final light = colors.hue(hue).container;
    return AnimatedContainer(
      duration: context.fc.motion.duration(FcMove.fade),
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: isWide
              ? const AlignmentDirectional(-0.54, 0)
              : Alignment(0, share - 1),
          radius: isWide ? 0.8 : 0.95,
          colors: [Color.lerp(page, light, colors.isDark ? 0.75 : 1)!, page],
        ),
      ),
    );
  }
}

/// Lets the parts of a page appear one after the other, once.
class Appearing extends StatefulWidget {
  const Appearing({required this.index, required this.child, super.key});

  /// Position in the order of appearance.
  final int index;
  final Widget child;

  @override
  State<Appearing> createState() => _AppearingState();
}

class _AppearingState extends State<Appearing>
    with SingleTickerProviderStateMixin {
  static const _step = Duration(milliseconds: 70);
  static const _rise = Duration(milliseconds: 420);

  late final _time = AnimationController(
    vsync: this,
    duration: _step * widget.index + _rise,
  );
  late final Animation<double> _shown = CurvedAnimation(
    parent: _time,
    curve: Interval(
      (_step * widget.index).inMicroseconds / _time.duration!.inMicroseconds,
      1,
      curve: Curves.easeOutCubic,
    ),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_time.status != AnimationStatus.dismissed) return;
    context.fc.motion.reduced ? _time.value = 1 : _time.forward();
  }

  @override
  void dispose() {
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: _shown,
    child: AnimatedBuilder(
      animation: _shown,
      builder: (context, child) => Transform.translate(
        offset: Offset(0, FcSpace.x5 * (1 - _shown.value)),
        child: child,
      ),
      child: widget.child,
    ),
  );
}
