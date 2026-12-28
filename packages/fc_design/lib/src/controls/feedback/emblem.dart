import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart'
    show MaterialShapeBorder, MaterialShapes;

import '../../foundation/icons.dart';
import '../../foundation/theme.dart';

/// The large symbol at the top of a page about one thing, or of one with nothing
/// on it: on a rounded square on iOS, on one of the shapes of Material 3
/// Expressive on Android.
class FcEmblem extends StatelessWidget {
  const FcEmblem(
    this.icon, {
    this.isSmall = false,
    this.isLit = true,
    super.key,
  });

  final FcIcon icon;

  /// For two next to each other.
  final bool isSmall;

  /// Without color it stands for something that is not there yet.
  final bool isLit;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: isLit ? fc.colors.accentContainer : fc.colors.fill,
        shape: fc.isApple
            ? fc.shape.rounded(fc.shape.card)
            : MaterialShapeBorder(shape: MaterialShapes.cookie9Sided),
      ),
      child: SizedBox.square(
        dimension: switch (fc.isApple) {
          true => isSmall ? 72 : 80,
          false => isSmall ? 84 : 96,
        },
        child: Center(
          child: FcIconView(
            icon,
            size: isSmall ? 34 : 40,
            color: isLit
                ? fc.colors.onAccentContainer
                : fc.colors.textSecondary,
          ),
        ),
      ),
    );
  }
}
