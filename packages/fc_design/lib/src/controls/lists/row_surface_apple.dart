import 'package:flutter/widgets.dart';

import '../../foundation/metrics.dart';
import '../../foundation/motion.dart';
import '../../foundation/theme.dart';
import '../pressable.dart';
import '../tappable.dart';
import 'row_scope.dart';
import 'row_surface.dart';

/// A row of an inset grouped list. The group has no background of its own: every
/// row draws its part, so that rows can be built lazily and swiped away.
class AppleRowSurface extends StatelessWidget {
  const AppleRowSurface(this.surface, {super.key});

  final RowSurface surface;

  @override
  Widget build(BuildContext context) {
    final onTap = surface.onTap;
    final onLongPress = surface.onLongPress;
    if (onTap == null && onLongPress == null) {
      return _paint(context, pressed: false, hovered: false, focused: false);
    }
    return Pressable(
      onTap: onTap,
      onLongPress: onLongPress,
      focusNode: surface.focusNode,
      autofocus: surface.autofocus,
      builder: (context, state) => _paint(
        context,
        pressed: state.pressed,
        hovered: state.hovered,
        focused: state.focused,
      ),
    );
  }

  Widget _paint(
    BuildContext context, {
    required bool pressed,
    required bool hovered,
    required bool focused,
  }) {
    final fc = context.fc;
    final scope = RowScope.of(context);
    final detached = scope?.detached ?? false;
    final first = (scope?.first ?? true) || detached;
    final last = (scope?.last ?? true) || detached;
    final color = fc.colors.card;
    final radius = Radius.circular(fc.shape.group);
    final corners = BorderRadius.vertical(
      top: first ? radius : Radius.zero,
      bottom: last ? radius : Radius.zero,
    );
    return AnimatedContainer(
      // Lights up at once and fades out.
      duration: pressed ? Duration.zero : fc.motion.duration(FcMove.fade),
      decoration: _RowDecoration(
        color: pressed
            ? Color.alphaBlend(fc.colors.pressed, color)
            : hovered
            ? Color.alphaBlend(
                fc.colors.pressed.withValues(alpha: fc.colors.pressed.a / 2),
                color,
              )
            : color,
        corners: corners,
        selection: surface.selected
            ? fc.colors.accentContainer
            : fc.colors.accentContainer.withValues(alpha: 0),
        // Covers the seam that antialiasing leaves between two rows while the
        // list scrolls by fractions of a pixel.
        bleed: last ? 0 : 1 / MediaQuery.devicePixelRatioOf(context),
        focus: focused ? BorderSide(color: fc.colors.accent, width: 3) : null,
      ),
      child: surface.builder(
        context,
        last || pressed || surface.selected
            ? BorderSide.none
            : hairline(context),
      ),
    );
  }
}

class _RowDecoration extends Decoration {
  const _RowDecoration({
    required this.color,
    required this.corners,
    required this.bleed,
    required this.selection,
    this.focus,
  });

  final Color color;
  final BorderRadius corners;
  final double bleed;

  /// Of the shape inside of the row that marks the page next to the list.
  final Color selection;
  final BorderSide? focus;

  @override
  Decoration? lerpFrom(Decoration? a, double t) => a is _RowDecoration
      ? _RowDecoration(
          color: Color.lerp(a.color, color, t)!,
          corners: corners,
          bleed: bleed,
          selection: Color.lerp(a.selection, selection, t)!,
          focus: focus,
        )
      : super.lerpFrom(a, t);

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) =>
      _RowDecorationPainter(this);

  @override
  bool operator ==(Object other) =>
      other is _RowDecoration &&
      other.color == color &&
      other.corners == corners &&
      other.bleed == bleed &&
      other.selection == selection &&
      other.focus == focus;

  @override
  int get hashCode => Object.hash(color, corners, bleed, selection, focus);
}

class _RowDecorationPainter extends BoxPainter {
  _RowDecorationPainter(this.row);

  final _RowDecoration row;

  static const double _inset = FcSpace.x1;

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final size = configuration.size!;
    final rect = offset & Size(size.width, size.height + row.bleed);
    final paint = Paint()..color = row.color;
    if (row.corners == BorderRadius.zero) {
      canvas.drawRect(rect, paint);
    } else {
      canvas.drawRSuperellipse(row.corners.toRSuperellipse(rect), paint);
    }
    if (row.selection.a > 0) {
      canvas.drawRSuperellipse(
        RSuperellipse.fromRectAndRadius(
          (offset & size).deflate(_inset),
          Radius.circular(FcShape.inner(FcShape.ios.group, _inset)),
        ),
        Paint()..color = row.selection,
      );
    }
    if (row.focus case final focus?) {
      RoundedSuperellipseBorder(
        side: focus,
        borderRadius: row.corners,
      ).paint(canvas, offset & size);
    }
  }
}
