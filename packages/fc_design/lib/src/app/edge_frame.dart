import 'dart:math' as math;

import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';

import '../foundation/metrics.dart';
import '../foundation/theme.dart';
import 'focus_order.dart';

/// Content that fills the whole area, with bars over its edges.
///
/// [body] finds the space they cover in `MediaQuery.paddingOf`, already in the
/// frame in which a bar changes its height.
///
/// Each part is painted by itself. Any widget below a [LayoutBuilder] that is
/// built again makes all that is in the same layer be painted again, and that
/// would be the whole page for every few words of an answer.
class EdgeFrame extends StatelessWidget {
  /// For a page. [bottom] rides on the keyboard, and [body] ends where the
  /// keyboard begins, so that a field in it can scroll into view.
  const EdgeFrame({
    required this.body,
    this.top,
    this.bottom,
    this.float,
    super.key,
  }) : _ridesKeyboard = true;

  /// For the navigation of the app. [bottom] stays at the edge of the window, and
  /// the keyboard covers it.
  const EdgeFrame.fixed({required this.body, this.top, this.bottom, super.key})
    : _ridesKeyboard = false,
      float = null;

  final bool _ridesKeyboard;

  final Widget body;

  /// Takes its own height, including the space below the status bar.
  final Widget? top;

  /// Takes its own height. On a page the space of the keyboard, or of what else
  /// covers the bottom edge, is added below it. In [EdgeFrame.fixed] it contains
  /// that space itself.
  final Widget? bottom;

  /// Stands above [bottom] at the end edge.
  final Widget? float;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final order = FocusTraversalGroup.maybeOf(context) ?? FcFocusOrder();
    return FocusTraversalGroup(
      policy: OrderedTraversalPolicy(requestFocusCallback: FcFocusOrder.move),
      child: CustomMultiChildLayout(
        delegate: _Delegate(
          rides: _ridesKeyboard,
          keyboard: media.viewInsets.bottom,
          padding: media.padding,
          viewBottom: media.viewPadding.bottom,
          direction: Directionality.of(context),
        ),
        children: [
          LayoutId(
            id: _Slot.body,
            child: _part(
              order,
              1,
              RepaintBoundary(
                child: _Body(media: media, rides: _ridesKeyboard, child: body),
              ),
            ),
          ),
          if (bottom case final bottom?)
            LayoutId(
              id: _Slot.bottom,
              child: _part(
                order,
                3,
                RepaintBoundary(
                  child: LayoutBuilder(
                    builder: (context, constraints) => BottomRoom(
                      height: (constraints as _BottomConstraints).room,
                      child: bottom,
                    ),
                  ),
                ),
              ),
            ),
          if (float case final float?)
            LayoutId(id: _Slot.float, child: _part(order, 2, float)),
          if (top case final top?)
            LayoutId(
              id: _Slot.top,
              child: _part(order, 0, RepaintBoundary(child: top)),
            ),
        ],
      ),
    );
  }

  /// A screen reader and the Tab key go by the places of things, and what has scrolled
  /// under the bar is higher than the bar. They take the parts in the order of their
  /// [turn], and what is in a part in its own [order].
  static Widget _part(FocusTraversalPolicy order, double turn, Widget part) =>
      Semantics(
        container: true,
        explicitChildNodes: true,
        sortKey: OrdinalSortKey(turn),
        child: FocusTraversalOrder(
          order: NumericFocusOrder(turn),
          child: FocusTraversalGroup(policy: order, child: part),
        ),
      );
}

class _Body extends StatelessWidget {
  const _Body({required this.media, required this.rides, required this.child});

  final MediaQueryData media;
  final bool rides;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final insets = constraints as _BodyConstraints;
      final keyboard = media.viewInsets.bottom;
      return MediaQuery(
        data: media.copyWith(
          padding: media.padding.copyWith(
            top: insets.top,
            bottom: rides
                ? insets.bottom
                : math.max(0, insets.bottom - keyboard),
          ),
          viewPadding: media.viewPadding.copyWith(
            top: insets.top,
            bottom: insets.bottom,
          ),
          viewInsets: rides ? media.viewInsets.copyWith(bottom: 0) : null,
        ),
        child: _Covered(
          top: insets.top,
          bottom: insets.bottom,
          float: insets.float,
          child: child,
        ),
      );
    },
  );
}

/// What bars cover of the content. Lists take it out of `MediaQuery.paddingOf`
/// once they keep clear of it, and a field inside of them still needs it.
class _Covered extends InheritedWidget {
  const _Covered({
    required this.top,
    required this.bottom,
    required this.float,
    required super.child,
  });

  final double top;
  final double bottom;

  /// Height of what floats above [bottom]. A finger can scroll it away, and rows
  /// beside it can be read.
  final double float;

  @override
  bool updateShouldNotify(_Covered old) =>
      // [float] is only read when the focus moves.
      top != old.top || bottom != old.bottom;
}

/// How high something at the bottom of a page can be before it reaches the bar at
/// the top. A phone on its side with the keyboard leaves very little.
class BottomRoom extends InheritedWidget {
  const BottomRoom({required this.height, required super.child, super.key});

  final double height;

  /// Without a limit outside of a page.
  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<BottomRoom>()?.height ??
      double.infinity;

  @override
  bool updateShouldNotify(BottomRoom oldWidget) => height != oldWidget.height;
}

/// The room a text field needs around its cursor, so that it scrolls out from
/// under the bars and not only above the keyboard.
EdgeInsets fieldScrollPadding(BuildContext context) =>
    _roomBetween(context.dependOnInheritedWidgetOfExactType<_Covered>());

/// The same for what gets the focus of a keyboard, which is not known in a build.
EdgeInsets focusScrollPadding(BuildContext context) {
  final covered = context.getInheritedWidgetOfExactType<_Covered>();
  final float = context.getInheritedWidgetOfExactType<FocusRoom>();
  final room =
      _roomBetween(covered) + EdgeInsets.only(bottom: float?.bottom ?? 0);
  final isApple =
      context.getInheritedWidgetOfExactType<FcTheme>()?.data.isApple ?? true;
  if (isApple) return room;
  // The mark around it may not be under the floating button nor fade out, and the
  // line around a field, whose label stands above the text, not under the bar.
  return room +
      EdgeInsets.only(
        top: FcSpace.x2,
        bottom:
            math.max(covered?.float ?? 0, shadeAboveDock) +
            FcSpace.x2 -
            FcSpace.x5,
      );
}

/// How far content fades out above what is docked on Android.
const double shadeAboveDock = FcSpace.x6;

/// Something floats over the end of [child], this high. What gets the focus of a
/// keyboard stays above it.
class FocusRoom extends InheritedWidget {
  const FocusRoom({required this.bottom, required super.child, super.key});

  final double bottom;

  // Looked up at the moment when the focus moves.
  @override
  bool updateShouldNotify(FocusRoom oldWidget) => false;
}

EdgeInsets _roomBetween(_Covered? covered) => EdgeInsets.fromLTRB(
  FcSpace.x5,
  (covered?.top ?? 0) + FcSpace.x5,
  FcSpace.x5,
  (covered?.bottom ?? 0) + FcSpace.x5,
);

enum _Slot { body, bottom, float, top }

/// Hands the measured heights of the bars to the body within the same layout.
class _BodyConstraints extends BoxConstraints {
  _BodyConstraints(
    super.size, {
    required this.top,
    required this.bottom,
    required this.float,
  }) : super.tight();

  final double top;
  final double bottom;
  final double float;

  @override
  bool operator ==(Object other) =>
      super == other &&
      other is _BodyConstraints &&
      other.top == top &&
      other.bottom == bottom &&
      other.float == float;

  @override
  int get hashCode => Object.hash(super.hashCode, top, bottom, float);
}

/// Tells the bar at the bottom about the one at the top. It may be higher than
/// [room]: what is covered at its top is better than buttons that are not there.
class _BottomConstraints extends BoxConstraints {
  _BottomConstraints(BoxConstraints all, {required double top})
    : room = math.max(0, all.maxHeight - top),
      super(
        minWidth: all.minWidth,
        maxWidth: all.maxWidth,
        maxHeight: all.maxHeight,
      );

  final double room;

  @override
  bool operator ==(Object other) =>
      super == other && other is _BottomConstraints && other.room == room;

  @override
  int get hashCode => Object.hash(super.hashCode, room);
}

class _Delegate extends MultiChildLayoutDelegate {
  _Delegate({
    required this.rides,
    required this.keyboard,
    required this.padding,
    required this.viewBottom,
    required this.direction,
  });

  final bool rides;
  final double keyboard;
  final EdgeInsets padding;
  final double viewBottom;
  final TextDirection direction;

  @override
  void performLayout(Size size) {
    // What is below the bottom bar: the keyboard, or without it the home
    // indicator or a tab bar. Flutter shrinks the padding while the keyboard
    // comes up, so the sum moves without a jump.
    final below = rides ? keyboard + padding.bottom : 0.0;
    final loose = BoxConstraints(
      minWidth: size.width,
      maxWidth: size.width,
      maxHeight: math.max(0, size.height - below),
    );

    var top = padding.top;
    if (hasChild(_Slot.top)) {
      top = layoutChild(_Slot.top, loose).height;
      positionChild(_Slot.top, Offset.zero);
    }
    var bar = 0.0;
    if (hasChild(_Slot.bottom)) {
      bar = layoutChild(
        _Slot.bottom,
        _BottomConstraints(loose, top: top),
      ).height;
      positionChild(_Slot.bottom, Offset(0, size.height - below - bar));
    }
    var above = 0.0;
    if (hasChild(_Slot.float)) {
      final float = layoutChild(_Slot.float, loose.loosen());
      above = float.height;
      positionChild(
        _Slot.float,
        Offset(
          direction == TextDirection.ltr
              ? size.width - float.width - padding.right
              : padding.left,
          size.height - below - bar - float.height,
        ),
      );
    }
    layoutChild(
      _Slot.body,
      _BodyConstraints(
        Size(size.width, math.max(0, size.height - (rides ? keyboard : 0))),
        top: top,
        bottom: rides ? bar + padding.bottom : (bar > 0 ? bar : viewBottom),
        float: above,
      ),
    );
    positionChild(_Slot.body, Offset.zero);
  }

  @override
  bool shouldRelayout(_Delegate oldDelegate) =>
      rides != oldDelegate.rides ||
      keyboard != oldDelegate.keyboard ||
      padding != oldDelegate.padding ||
      viewBottom != oldDelegate.viewBottom ||
      direction != oldDelegate.direction;
}
