import 'package:flutter/widgets.dart';

import '../foundation/icons.dart';
import '../foundation/palette.dart';
import '../foundation/theme.dart';
import 'action.dart';
import 'button_apple.dart';
import 'button_material.dart';
import 'overlays/menu.dart';

enum FcButtonKind {
  /// Filled. At most one on a screen.
  primary,

  /// Tinted.
  secondary,

  /// Text only.
  plain,
}

enum FcButtonSize {
  /// Inside of a row or a card.
  small,
  regular,

  /// The one action of a page or a sheet.
  large,
}

/// A button with a verb on it.
class FcButton extends StatelessWidget {
  const FcButton({
    required this.label,
    required this.onPressed,
    this.icon,
    this.kind = FcButtonKind.primary,
    this.size = FcButtonSize.regular,
    this.destructive = false,
    this.busy = false,
    this.expand = false,
    this.tint,
    this.focusNode,
    this.autofocus = false,
    super.key,
  });

  final String label;

  /// Null disables the button.
  final VoidCallback? onPressed;

  final FcIcon? icon;
  final FcButtonKind kind;
  final FcButtonSize size;

  /// Red. For what cannot be undone or takes something away.
  final bool destructive;

  /// Shows that it is at work, keeps its width and takes no taps.
  final bool busy;

  /// Takes the whole width.
  final bool expand;

  /// Colors of an agent, inside of its chat. Defaults to the accent of the app.
  final HueColors? tint;

  final FocusNode? focusNode;
  final bool autofocus;

  @override
  Widget build(BuildContext context) =>
      context.fc.isApple ? AppleButton(this) : MaterialFcButton(this);
}

/// A button that only shows a symbol. [label] is what screen readers say and what
/// a long press shows.
class FcIconButton extends StatelessWidget {
  const FcIconButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.kind = FcButtonKind.plain,
    this.selected = false,
    this.tint,
    this.menu = const [],
    this.size = FcButtonSize.regular,
    this.busy = false,
    this.quiet = false,
    super.key,
  });

  final FcIcon icon;
  final String label;

  /// Null disables the button, unless there is a [menu].
  final VoidCallback? onPressed;

  final FcButtonKind kind;

  /// For toggles that are on.
  final bool selected;

  final HueColors? tint;

  /// Opens on a tap, or on a long press if there is also [onPressed].
  final List<FcAction> menu;

  final FcButtonSize size;

  /// Shows that it is at work and takes no taps.
  final bool busy;

  /// In the color of supporting text, for a side matter like the x of a row.
  final bool quiet;

  @override
  Widget build(BuildContext context) {
    Widget button(VoidCallback? onTap, VoidCallback? onLongPress) =>
        context.fc.isApple
        ? AppleIconButton(this, onTap: onTap, onLongPress: onLongPress)
        : MaterialFcIconButton(this, onTap: onTap, onLongPress: onLongPress);
    if (busy) return button(null, null);
    if (menu.isEmpty) return button(onPressed, null);
    return FcMenu(
      actions: menu,
      builder: (context, open) =>
          button(onPressed ?? open, onPressed == null ? null : open),
    );
  }
}
