import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'dart:ui' show clampDouble;

import 'package:flutter/physics.dart';
import 'package:flutter/widgets.dart';

import '../../app/strings.dart';
import '../../foundation/metrics.dart';
import '../../foundation/motion.dart';
import '../../foundation/theme.dart';
import '../action.dart';
import 'menu_panel.dart';
import 'notice_center.dart';
import 'overlay.dart';

/// A menu over everything else. Pops with the action that was chosen; the caller
/// runs it.
class MenuRoute extends PopupRoute<FcAction> {
  MenuRoute({
    required this.actions,
    required this.anchor,
    required this.motion,
    required this.isApple,
    required this.surroundings,
    this.at,
    this.picture,
    this.radius = 0,
    this.onGone,
  });

  final List<FcAction> actions;

  /// The control or the content the menu belongs to.
  final Rect anchor;

  /// Where the finger or the mouse was.
  final Offset? at;

  /// The content itself, lifted off the page.
  final ui.Image? picture;

  final double radius;
  final FcMotion motion;
  final bool isApple;
  final Surroundings surroundings;

  /// The menu has left the screen.
  final VoidCallback? onGone;

  static const _opens = SpringDescription(
    mass: 1,
    stiffness: 332,
    damping: 29.2,
  );
  static const _closes = SpringDescription(
    mass: 1,
    stiffness: 284,
    damping: 28.7,
  );

  @override
  Duration get transitionDuration =>
      motion.duration(motion.reduced ? FcMove.fade : FcMove.regular);

  @override
  Duration get reverseTransitionDuration => motion.duration(
    motion.reduced || !isApple ? FcMove.fade : FcMove.regular,
  );

  @override
  Simulation? createSimulation({required bool forward}) {
    if (motion.reduced || !forward && !isApple) return null;
    return SpringSimulation(
      switch ((isApple, forward)) {
        (true, true) => _opens,
        (true, false) => _closes,
        (false, _) => motion.spring(FcMove.quick),
      },
      controller!.value,
      forward ? 1 : 0,
      controller!.velocity,
      snapToEnd: true,
      tolerance: const Tolerance(distance: 0.005, velocity: 0.05),
    );
  }

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => null;

  NoticeCenter? _notices;

  @override
  TickerFuture didPush() {
    _notices = NoticeCenter.on(navigator!.overlay!)..menus.value += 1;
    return super.didPush();
  }

  @override
  bool didPop(FcAction? result) {
    _letNoticesBack();
    return super.didPop(result);
  }

  void _letNoticesBack() {
    _notices?.menus.value -= 1;
    _notices = null;
  }

  @override
  void dispose() {
    // The tree may be coming apart, and a notice must not change it now.
    if (_notices != null) scheduleMicrotask(_letNoticesBack);
    onGone?.call();
    super.dispose();
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => surroundings.wrap(
    Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label: context.strings.menu,
      child: picture == null ? _Plain(this) : _Lifted(this),
    ),
  );
}

/// The part of the window a menu may use.
Rect _room(BuildContext context) {
  final media = MediaQuery.of(context);
  final insets = EdgeInsets.fromLTRB(
    math.max(media.padding.left, FcSpace.x2),
    math.max(media.padding.top, FcSpace.x2),
    math.max(media.padding.right, FcSpace.x2),
    math.max(
      math.max(media.padding.bottom, FcSpace.x2),
      media.viewInsets.bottom + FcSpace.x2,
    ),
  );
  return insets.deflateRect(Offset.zero & media.size);
}

class _Plain extends StatelessWidget {
  const _Plain(this.route);

  final MenuRoute route;

  @override
  Widget build(BuildContext context) {
    final at = route.at;
    // The menu of a control hangs below it, that of a place starts there.
    final anchor = at == null ? route.anchor : at & Size.zero;
    final origin = anchor.center;
    final animation = route.animation!;
    return AnimatedBuilder(
      animation: animation,
      builder: (context, child) {
        final t = animation.value;
        final scale = route.motion.reduced
            ? 1.0
            : ui.lerpDouble(route.isApple ? 0.4 : 0.8, 1, t)!;
        return Opacity(
          opacity: math.min(1, t * (route.isApple ? 1.6 : 2)),
          child: Transform(
            origin: origin,
            transform: Matrix4.diagonal3Values(scale, scale, 1),
            child: child,
          ),
        );
      },
      child: CustomSingleChildLayout(
        delegate: _PlainLayout(
          anchor: anchor,
          room: _room(context),
          gap: at != null
              ? 0
              : route.isApple
              ? FcSpace.x2
              : FcSpace.x1,
          rtl: Directionality.of(context) == TextDirection.rtl,
        ),
        child: MenuPanel(
          actions: route.actions,
          onChosen: (action) => Navigator.pop(context, action),
        ),
      ),
    );
  }
}

/// Below the anchor if there is room, otherwise above it, otherwise where there is
/// more. Always inside of [room].
class _PlainLayout extends SingleChildLayoutDelegate {
  const _PlainLayout({
    required this.anchor,
    required this.room,
    required this.gap,
    required this.rtl,
  });

  final Rect anchor;
  final Rect room;
  final double gap;
  final bool rtl;

  double get _below => room.bottom - anchor.bottom - gap;
  double get _above => anchor.top - gap - room.top;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final most = math.max(_below, _above);
    return BoxConstraints(
      maxWidth: room.width,
      // An anchor that fills the window is covered rather than respected.
      maxHeight: most < 200 ? room.height : most,
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    // At the side of the anchor that is closer to the edge of the window.
    final startsLeft = anchor.width == 0
        ? !rtl
        : (anchor.center.dx - size.width / 2).abs() < 1
        ? !rtl
        : anchor.center.dx < size.width / 2;
    final x = startsLeft ? anchor.left : anchor.right - childSize.width;
    final down =
        childSize.height <= _below ||
        childSize.height > _above && _below >= _above;
    final y = down ? anchor.bottom + gap : anchor.top - gap - childSize.height;
    return Offset(
      x.clamp(room.left, math.max(room.left, room.right - childSize.width)),
      y.clamp(room.top, math.max(room.top, room.bottom - childSize.height)),
    );
  }

  @override
  bool shouldRelayout(_PlainLayout oldDelegate) =>
      anchor != oldDelegate.anchor ||
      room != oldDelegate.room ||
      gap != oldDelegate.gap ||
      rtl != oldDelegate.rtl;
}

enum _Part { picture, menu }

/// The content comes forward while the page behind it goes out of focus. The menu
/// is below it, and it moves only as far as the menu needs.
class _Lifted extends StatelessWidget {
  const _Lifted(this.route);

  final MenuRoute route;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final animation = route.animation!;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final left = route.anchor.width > MediaQuery.widthOf(context) * 0.6
        ? !rtl
        : route.anchor.center.dx < MediaQuery.widthOf(context) / 2;
    final shape = fc.shape.rounded(route.radius);
    return Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedBuilder(
              animation: animation,
              builder: (context, _) {
                final t = animation.value;
                final dim = ColoredBox(
                  color: fc.colors.scrim.withValues(
                    alpha: (fc.colors.isDark ? 0.45 : 0.18) * t,
                  ),
                );
                return fc.solidGlass || t == 0
                    ? dim
                    : BackdropFilter(
                        filter: ui.ImageFilter.blur(
                          sigmaX: 10 * t,
                          sigmaY: 10 * t,
                          tileMode: TileMode.mirror,
                        ),
                        child: dim,
                      );
              },
            ),
          ),
        ),
        CustomMultiChildLayout(
          delegate: _LiftedLayout(
            t: animation,
            still: route.motion.reduced,
            anchor: route.anchor,
            room: _room(context),
            left: left,
          ),
          children: [
            LayoutId(
              id: _Part.picture,
              child: ExcludeSemantics(
                child: IgnorePointer(
                  child: AnimatedBuilder(
                    animation: animation,
                    builder: (context, child) => DecoratedBox(
                      decoration: ShapeDecoration(
                        shape: shape,
                        color: fc.colors.card.withValues(
                          alpha: animation.value,
                        ),
                        shadows: [
                          BoxShadow(
                            color: fc.colors.shadow.withValues(
                              alpha: 0.2 * animation.value,
                            ),
                            blurRadius: 30,
                            offset: const Offset(0, 10),
                          ),
                        ],
                      ),
                      child: child,
                    ),
                    child: ClipPath(
                      clipper: ShapeBorderClipper(shape: shape),
                      child: RawImage(image: route.picture, fit: BoxFit.fill),
                    ),
                  ),
                ),
              ),
            ),
            LayoutId(
              id: _Part.menu,
              child: AnimatedBuilder(
                animation: animation,
                builder: (context, child) => Opacity(
                  opacity: math.min(1, animation.value * 1.6),
                  child: Transform.scale(
                    scale: route.motion.reduced
                        ? 1
                        : ui.lerpDouble(0.3, 1, animation.value),
                    alignment: left ? Alignment.topLeft : Alignment.topRight,
                    child: child,
                  ),
                ),
                child: MenuPanel(
                  actions: route.actions,
                  onChosen: (action) => Navigator.pop(context, action),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _LiftedLayout extends MultiChildLayoutDelegate {
  _LiftedLayout({
    required this.t,
    required this.still,
    required this.anchor,
    required this.room,
    required this.left,
  }) : super(relayout: t);

  final Animation<double> t;
  final bool still;
  final Rect anchor;
  final Rect room;
  final bool left;

  static const _gap = FcSpace.x3;

  @override
  void performLayout(Size size) {
    final menu = layoutChild(
      _Part.menu,
      BoxConstraints(maxWidth: room.width, maxHeight: room.height * 0.72),
    );
    // Something higher than what is left becomes smaller, as a whole.
    final share = math.min(
      1.0,
      math.min(
        (room.height - menu.height - _gap) / anchor.height,
        room.width / anchor.width,
      ),
    );
    final lifted = anchor.size * math.max(0.1, share);
    final top = clampDouble(
      anchor.top,
      room.top,
      math.max(room.top, room.bottom - menu.height - _gap - lifted.height),
    );
    final x = share == 1
        ? anchor.left
        : clampDouble(
            anchor.center.dx - lifted.width / 2,
            room.left,
            math.max(room.left, room.right - lifted.width),
          );
    final target = Offset(x, top) & lifted;
    final now = still ? target : Rect.lerp(anchor, target, t.value)!;
    layoutChild(_Part.picture, BoxConstraints.tight(now.size));
    positionChild(_Part.picture, now.topLeft);
    positionChild(
      _Part.menu,
      Offset(
        (left ? target.left : target.right - menu.width).clamp(
          room.left,
          math.max(room.left, room.right - menu.width),
        ),
        now.bottom + _gap,
      ),
    );
  }

  @override
  bool shouldRelayout(_LiftedLayout oldDelegate) =>
      t != oldDelegate.t ||
      still != oldDelegate.still ||
      anchor != oldDelegate.anchor ||
      room != oldDelegate.room ||
      left != oldDelegate.left;
}
