import 'package:flutter/widgets.dart';

import '../foundation/icons.dart';
import '../foundation/palette.dart';
import '../foundation/theme.dart';
import 'chip_apple.dart';
import 'chip_material.dart';

/// A small piece of data that can be chosen or taken away: a filter, an attached
/// file, a suggestion.
class FcChip extends StatelessWidget {
  const FcChip({
    required this.label,
    this.icon,
    this.leading,
    this.selected = false,
    this.onTap,
    this.onRemove,
    this.tone,
    super.key,
  });

  final String label;
  final FcIcon? icon;

  /// In place of [icon]: an orb, a thumbnail. At most 24 high.
  final Widget? leading;

  final bool selected;

  /// Null makes it a label that cannot be tapped.
  final VoidCallback? onTap;

  /// Adds a button that takes it away.
  final VoidCallback? onRemove;

  final FcTone? tone;

  @override
  Widget build(BuildContext context) =>
      context.fc.isApple ? AppleChip(this) : MaterialFcChip(this);
}
