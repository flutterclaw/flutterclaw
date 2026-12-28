import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show InkWell, Material;

import '../../foundation/metrics.dart';
import '../../foundation/motion.dart';
import '../../foundation/theme.dart';
import '../focus_mark.dart';
import '../pressable.dart';
import 'row_scope.dart';

/// Full width at rest; what is selected or pressed becomes a shape of its own,
/// free of the edges of the pane.
class PlainSurface extends StatelessWidget {
  const PlainSurface({
    required this.selected,
    required this.onTap,
    required this.builder,
    super.key,
  });

  final bool selected;
  final VoidCallback? onTap;

  /// Builds the row. It is `quiet` when no line should follow it.
  final Widget Function(BuildContext context, {required bool quiet}) builder;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final detached = RowScope.of(context)?.detached ?? false;
    if (!fc.isApple) {
      final shape = _Inset(fc.shape.rounded(fc.shape.card), FcSpace.x1);
      return FocusMark(
        gap: MaterialOutline.inside,
        shape: fc.shape.rounded(fc.shape.card),
        placesOf: (box) => [shape.inner(Offset.zero & box.size)],
        child: Material(
          color: selected
              ? fc.colors.accentContainer
              : detached
              ? fc.colors.page
              : fc.colors.page.withValues(alpha: 0),
          shape: shape,
          child: InkWell(
            onTap: onTap,
            customBorder: shape,
            excludeFromSemantics: true,
            child: builder(context, quiet: true),
          ),
        ),
      );
    }
    return Pressable(
      onTap: onTap,
      builder: (context, state) {
        final lit = state.pressed || state.hovered;
        final color = selected
            ? fc.colors.accentContainer
            : lit
            ? fc.colors.pressed.withValues(
                alpha: fc.colors.pressed.a * (state.pressed ? 1 : 0.5),
              )
            : detached
            ? fc.colors.page
            : null;
        return FocusRing(
          visible: state.focused,
          radius: 0,
          child: AnimatedContainer(
            duration: lit ? Duration.zero : fc.motion.duration(FcMove.fade),
            decoration: selected
                ? ShapeDecoration(
                    color: color,
                    shape: _Inset(fc.shape.rounded(fc.shape.card), FcSpace.x2),
                  )
                : ShapeDecoration(
                    color: color ?? fc.colors.page.withValues(alpha: 0),
                    shape: const RoundedRectangleBorder(),
                  ),
            child: builder(context, quiet: selected || state.pressed),
          ),
        );
      },
    );
  }
}

/// [shape], smaller at the sides. Two that are the same have to be equal, or a
/// row that is built again moves from one to the other for a dozen pictures.
@immutable
class _Inset extends ShapeBorder {
  const _Inset(this.shape, this.inset);

  final ShapeBorder shape;
  final double inset;

  Rect inner(Rect rect) => Rect.fromLTRB(
    rect.left + inset,
    rect.top,
    rect.right - inset,
    rect.bottom,
  );

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      shape.getInnerPath(inner(rect), textDirection: textDirection);

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      shape.getOuterPath(inner(rect), textDirection: textDirection);

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {}

  @override
  ShapeBorder scale(double t) => _Inset(shape.scale(t), inset * t);

  @override
  bool operator ==(Object other) =>
      other is _Inset && other.shape == shape && other.inset == inset;

  @override
  int get hashCode => Object.hash(shape, inset);
}
