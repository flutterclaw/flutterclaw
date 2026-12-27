import 'package:flutter/widgets.dart';

import '../controls/action.dart';
import '../foundation/icons.dart';

/// A button of a bar.
@immutable
final class FcBarItem {
  const FcBarItem({
    required this.id,
    required this.label,
    required this.icon,
    this.onPressed,
    this.menu = const [],
    this.prominent = false,
    this.badge = 0,
    this.selected = false,
    this.group = 0,
    this.showLabel = false,
  });

  /// Unique within its page and stable, so that the bar can morph.
  final String id;

  /// Read by screen readers and shown where the bar has no room for icons.
  final String label;
  final FcIcon icon;

  /// Null together with an empty [menu] shows the button disabled.
  final VoidCallback? onPressed;

  /// Opened by a tap, or by a long press if there is [onPressed] as well.
  final List<FcAction> menu;

  /// The one main action of a page: filled with the accent.
  final bool prominent;

  /// A count that waits for the user. 0 shows nothing.
  final int badge;

  /// For an item that switches something on and off.
  final bool selected;

  /// Neighbors with the same number share one piece of glass on iOS.
  final int group;

  /// Shows [label] instead of the icon: "Edit", "Done", "Cancel".
  final bool showLabel;

  bool get enabled => onPressed != null || menu.isNotEmpty;
}
