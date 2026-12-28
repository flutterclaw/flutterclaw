import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart'
    show MaterialShapeBorder, MaterialShapes;

import '../../foundation/icons.dart';
import '../../foundation/theme.dart';

/// The large symbol at the top of a page about one thing, or of one with nothing
/// on it: on a rounded square on iOS, on one of the shapes of Material 3
/// Expressive on Android.
class FcEmblem extends StatelessWidget {
  const FcEmblem(this.icon, {super.key});

  final FcIcon icon;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: fc.colors.accentContainer,
        shape: fc.isApple
            ? fc.shape.rounded(fc.shape.card)
            : MaterialShapeBorder(shape: MaterialShapes.cookie9Sided),
      ),
      child: SizedBox.square(
        dimension: fc.isApple ? 80 : 96,
        child: Center(
          child: FcIconView(icon, size: 40, color: fc.colors.onAccentContainer),
        ),
      ),
    );
  }
}
