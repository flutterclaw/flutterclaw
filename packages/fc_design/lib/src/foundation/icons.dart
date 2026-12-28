import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter/widgets.dart';

import 'theme.dart';

part 'icons.g.dart';

/// Shows an icon in the style of the platform.
///
/// Give it a [label] when it is the only thing that says what something is or
/// does. Next to a text that says the same it has none.
class FcIconView extends StatelessWidget {
  const FcIconView(
    this.icon, {
    this.size,
    this.color,
    this.fill = 0,
    this.label,
    super.key,
  });

  final FcIcon icon;

  /// Defaults to the size of the surrounding icon theme.
  final double? size;

  /// Defaults to the color of the surrounding icon theme.
  final Color? color;

  /// From 0, outlined, to 1, filled; marks what is selected. On iOS there is
  /// nothing in between, and only destinations have a filled glyph.
  final double fill;

  /// Players draw these solid on both platforms.
  static const _solid = {FcIcon.play, FcIcon.pause, FcIcon.stop};

  /// Read by screen readers.
  final String? label;

  @override
  Widget build(BuildContext context) {
    final apple = context.fc.isApple;
    final data = icon.data(apple: apple, filled: fill >= 0.5);
    final view = Icon(
      data,
      size: size,
      color: color,
      fill: apple ? null : (_solid.contains(icon) ? 1 : fill),
      semanticLabel: label,
    );
    // The font of Material knows which symbols point along the text; that of
    // Cupertino has the same symbols without this knowledge.
    final mirrored =
        !data.matchTextDirection &&
        icon.data(apple: false).matchTextDirection &&
        Directionality.of(context) == TextDirection.rtl;
    return mirrored ? Transform.flip(flipX: true, child: view) : view;
  }
}
