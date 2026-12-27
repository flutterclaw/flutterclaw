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

  /// From 0, outlined, to 1, filled. Only on Android; marks what is selected.
  final double fill;

  /// Read by screen readers.
  final String? label;

  @override
  Widget build(BuildContext context) {
    final apple = context.fc.isApple;
    return Icon(
      icon.data(apple: apple),
      size: size,
      color: color,
      fill: apple ? null : fill,
      semanticLabel: label,
    );
  }
}
