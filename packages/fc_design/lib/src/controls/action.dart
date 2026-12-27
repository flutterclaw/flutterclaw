import 'package:flutter/widgets.dart';

import '../foundation/icons.dart';
import '../foundation/palette.dart';

/// An entry of a menu, of an action sheet, of a swipe or of a bar.
@immutable
final class FcAction {
  const FcAction({
    required this.label,
    required this.onSelected,
    this.short,
    this.icon,
    this.subtitle,
    this.destructive = false,
    this.selected = false,
    this.section = 0,
    this.children = const [],
    this.value,
    this.tone,
  });

  final String label;

  /// One word in place of [label] on the narrow buttons of a swipe. Screen
  /// readers hear the whole label.
  final String? short;

  /// Null shows the entry as unavailable. Runs after the menu has closed.
  final VoidCallback? onSelected;

  final FcIcon? icon;

  /// A second, quieter line.
  final String? subtitle;

  /// Red. For what cannot be undone or takes something away.
  final bool destructive;

  /// Shows a checkmark: the current one of several values.
  final bool selected;

  /// Entries with the same number stand together, with a gap to the others.
  final int section;

  /// Opens a further menu in place of running [onSelected].
  final List<FcAction> children;

  /// What `showFcActions` returns when this one is chosen.
  final Object? value;

  /// The color behind it in a swipe: red if [destructive], otherwise this, and
  /// without it the accent for the first action of a side and gray for the others.
  final FcTone? tone;

  bool get enabled => onSelected != null || children.isNotEmpty;
}
