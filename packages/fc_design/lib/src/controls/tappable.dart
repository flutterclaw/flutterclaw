import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show InkWell, Material;

import '../foundation/motion.dart';
import '../foundation/theme.dart';
import 'focus_mark.dart';
import 'pressable.dart';

/// A surface that can be tapped, with the feedback of the platform: ink on
/// Android, a darker shade on iOS. Without a callback it is only a surface.
///
/// Says nothing to screen readers.
class TappableSurface extends StatelessWidget {
  const TappableSurface({
    required this.color,
    required this.radius,
    required this.child,
    this.side = BorderSide.none,
    this.onTap,
    this.onLongPress,
    this.focusNode,
    this.focusColor,
    this.focusGap = MaterialOutline.gap,
    super.key,
  });

  final Color color;
  final double radius;
  final BorderSide side;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final FocusNode? focusNode;

  /// On Android, where the outline of the theme would not be seen.
  final Color? focusColor;
  final double focusGap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final shape = fc.shape.rounded(radius, side: side);
    if (!fc.isApple) {
      final surface = Material(
        color: color,
        shape: shape,
        clipBehavior: onTap == null ? Clip.none : Clip.antiAlias,
        child: onTap == null && onLongPress == null
            ? child
            : InkWell(
                onTap: onTap,
                onLongPress: onLongPress,
                focusNode: focusNode,
                excludeFromSemantics: true,
                customBorder: shape,
                child: child,
              ),
      );
      return onTap == null && onLongPress == null
          ? surface
          : FocusMark(color: focusColor, gap: focusGap, child: surface);
    }
    Widget surface(Color color) => AnimatedContainer(
      duration: fc.motion.duration(FcMove.fade),
      decoration: ShapeDecoration(color: color, shape: shape),
      child: child,
    );
    if (onTap == null && onLongPress == null) {
      return DecoratedBox(
        decoration: ShapeDecoration(color: color, shape: shape),
        child: child,
      );
    }
    return Pressable(
      onTap: onTap,
      onLongPress: onLongPress,
      focusNode: focusNode,
      builder: (context, state) => FocusRing(
        visible: state.focused,
        radius: radius,
        child: surface(
          state.pressed || state.hovered
              ? Color.alphaBlend(
                  fc.colors.pressed.withValues(
                    alpha: fc.colors.pressed.a * (state.pressed ? 1 : 0.4),
                  ),
                  color,
                )
              : color,
        ),
      ),
    );
  }
}

/// The hairline that separates surfaces of the same color on iOS. One physical
/// pixel, and a full point with high contrast.
BorderSide hairline(BuildContext context) => BorderSide(
  color: context.colors.line,
  width: context.colors.highContrast
      ? 1
      : 1 / MediaQuery.devicePixelRatioOf(context),
);

/// Room for a finger around something small.
class MinTarget extends StatelessWidget {
  const MinTarget({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(
      minHeight: context.fc.target,
      minWidth: context.fc.target,
    ),
    child: Center(widthFactor: 1, heightFactor: 1, child: child),
  );
}
