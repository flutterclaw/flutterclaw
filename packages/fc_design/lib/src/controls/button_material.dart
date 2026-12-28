import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app/strings.dart';
import '../foundation/icons.dart';
import '../foundation/large_text.dart';
import '../foundation/palette.dart';
import '../foundation/theme.dart';
import '../material/spring_shape.dart';
import 'button.dart';
import 'button_label.dart';
import 'feedback/spinner.dart';
import 'focus_mark.dart';

ButtonSizeVariant _variant(FcButtonSize size) => switch (size) {
  FcButtonSize.small => ButtonSizeVariant.xSmall,
  FcButtonSize.regular => ButtonSizeVariant.small,
  FcButtonSize.large => ButtonSizeVariant.medium,
};

/// Null where the theme already has the right color.
({Color? fill, Color? ink}) _colorsOf(
  BuildContext context,
  FcButtonKind kind, {
  required bool destructive,
  HueColors? tint,
}) {
  final danger = context.colors.tone(FcTone.danger);
  return switch (kind) {
    FcButtonKind.primary when destructive => (
      fill: danger.solid,
      ink: danger.onSolid,
    ),
    FcButtonKind.primary => (fill: tint?.solid, ink: tint?.onSolid),
    FcButtonKind.secondary when destructive => (
      fill: danger.container,
      ink: danger.onContainer,
    ),
    FcButtonKind.secondary => (fill: tint?.container, ink: tint?.onContainer),
    FcButtonKind.plain when destructive => (fill: null, ink: danger.ink),
    FcButtonKind.plain => (
      fill: null,
      ink: tint?.solid ?? context.colors.accent,
    ),
  };
}

ButtonStyle _style(({Color? fill, Color? ink}) colors, {bool plain = false}) {
  WidgetStateProperty<Color?>? unlessDisabled(Color? color) => color == null
      ? null
      : WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled) ? null : color,
        );
  return ButtonStyle(
    // A text button has no container, whatever its state.
    backgroundColor: plain
        ? WidgetStatePropertyAll(colors.ink?.withValues(alpha: 0))
        : unlessDisabled(colors.fill),
    foregroundColor: unlessDisabled(colors.ink),
    iconColor: unlessDisabled(colors.ink),
    overlayColor: colors.ink == null
        ? null
        : WidgetStateProperty.resolveWith(
            (states) => switch (states) {
              _ when states.contains(WidgetState.pressed) =>
                colors.ink!.withValues(alpha: 0.10),
              _ when states.contains(WidgetState.hovered) =>
                colors.ink!.withValues(alpha: 0.08),
              _ when states.contains(WidgetState.focused) =>
                colors.ink!.withValues(alpha: 0.10),
              _ => null,
            },
          ),
  );
}

/// The Expressive button of `material_ui`. The primary one has corners on a
/// spring.
class MaterialFcButton extends StatelessWidget {
  const MaterialFcButton(this.button, {super.key});

  final FcButton button;

  @override
  Widget build(BuildContext context) {
    final FcButton(:kind, :icon, :busy) = button;
    final variant = _variant(button.size);
    final colors = _colorsOf(
      context,
      kind,
      destructive: button.destructive,
      tint: button.tint,
    );
    // A busy button looks alive but takes no taps, which Material can only do
    // with a callback that does nothing.
    final onPressed = busy && button.onPressed != null
        ? () {}
        : button.onPressed;

    Widget label = ButtonLabel(button.label);
    if (busy) {
      label = Stack(
        alignment: Alignment.center,
        children: [
          Visibility.maintain(visible: false, child: label),
          const FcSpinner(),
        ],
      );
    }

    Widget build(
      BuildContext context, [
      WidgetStatesController? states,
      ButtonStyle? shape,
    ]) {
      final style = _style(colors, plain: kind == FcButtonKind.plain).merge(
        shape ??
            ButtonStyle(
              sizeVariant: variant,
              shapeVariant: ButtonShapeVariant.round,
            ),
      );
      final child = icon == null || busy
          ? label
          : Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: button.size == FcButtonSize.small ? 4 : 8,
              children: [
                FcIconView(icon),
                Flexible(child: label),
              ],
            );
      return switch (kind) {
        FcButtonKind.primary => FilledButton(
          onPressed: onPressed,
          focusNode: button.focusNode,
          autofocus: button.autofocus,
          statesController: states,
          style: style,
          child: child,
        ),
        FcButtonKind.secondary => FilledButton.tonal(
          onPressed: onPressed,
          focusNode: button.focusNode,
          autofocus: button.autofocus,
          statesController: states,
          style: style,
          child: child,
        ),
        FcButtonKind.plain => TextButton(
          onPressed: onPressed,
          focusNode: button.focusNode,
          autofocus: button.autofocus,
          statesController: states,
          style: style,
          child: child,
        ),
      };
    }

    var result = kind == FcButtonKind.primary
        ? SpringShape(size: variant, builder: build)
        : build(context);
    result = FocusMark(child: result);
    if (button.expand) result = SizedBox(width: double.infinity, child: result);
    if (!busy) return result;
    return Semantics(
      container: true,
      button: true,
      enabled: false,
      label: button.label,
      value: context.strings.busy,
      excludeSemantics: true,
      child: AbsorbPointer(child: result),
    );
  }
}

/// The Expressive icon button, which becomes a rounded square when it is on.
class MaterialFcIconButton extends StatelessWidget {
  const MaterialFcIconButton(
    this.button, {
    this.onTap,
    this.onLongPress,
    super.key,
  });

  final FcIconButton button;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// Material's own sizes are for text of the usual size.
  ButtonStyle? _grown(BuildContext context) {
    if (symbolSize(context, 1) <= 1) return null;
    final (container, icon) = switch (button.size) {
      FcButtonSize.small => (32.0, 20.0),
      FcButtonSize.regular => (40.0, 24.0),
      FcButtonSize.large => (56.0, 24.0),
    };
    final grown = symbolSize(context, container);
    return ButtonStyle(
      minimumSize: WidgetStatePropertyAll(
        // A small one stands in a line or a field, which keeps its height.
        Size.square(
          button.size == FcButtonSize.small
              ? math.min(grown, context.fc.target)
              : grown,
        ),
      ),
      iconSize: WidgetStatePropertyAll(symbolSize(context, icon)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final FcIconButton(:kind, :selected, :busy) = button;
    final variant = _variant(button.size);
    final scheme = Theme.of(context).colorScheme;
    final own = _colorsOf(context, kind, destructive: false, tint: button.tint);
    // Always with a color for the symbol: otherwise Material prefers that of the
    // surrounding icons to that of the button.
    final colors = switch (kind) {
      FcButtonKind.primary => (
        fill: own.fill,
        ink: own.ink ?? scheme.onPrimary,
      ),
      _ when selected => (
        fill: button.tint?.container ?? context.colors.accentContainer,
        ink: button.tint?.onContainer ?? context.colors.onAccentContainer,
      ),
      FcButtonKind.secondary => (
        fill: own.fill,
        ink: own.ink ?? scheme.onSecondaryContainer,
      ),
      FcButtonKind.plain => (
        fill: null,
        ink: button.tint?.solid ?? scheme.onSurfaceVariant,
      ),
    };
    final style = _style(colors)
        .merge(ButtonStyle(sizeVariant: variant))
        .merge(_grown(context));
    final icon = busy
        ? const FcSpinner()
        : FcIconView(button.icon, fill: selected ? 1 : 0, label: button.label);
    final onPressed = busy ? () {} : onTap;
    // Not a toggle: a button that is off must not be read as one.
    final isSelected = selected ? true : null;
    final result = switch (kind) {
      FcButtonKind.primary => IconButton.filled(
        onPressed: onPressed,
        onLongPress: onLongPress,
        isSelected: isSelected,
        tooltip: button.label,
        style: style,
        icon: icon,
      ),
      FcButtonKind.secondary => IconButton.filledTonal(
        onPressed: onPressed,
        onLongPress: onLongPress,
        isSelected: isSelected,
        tooltip: button.label,
        style: style,
        icon: icon,
      ),
      FcButtonKind.plain when selected => IconButton.filledTonal(
        onPressed: onPressed,
        onLongPress: onLongPress,
        isSelected: true,
        tooltip: button.label,
        style: style,
        icon: icon,
      ),
      FcButtonKind.plain => IconButton(
        onPressed: onPressed,
        onLongPress: onLongPress,
        tooltip: button.label,
        style: style,
        icon: icon,
      ),
    };
    if (!busy) return FocusMark(child: result);
    return Semantics(
      container: true,
      button: true,
      enabled: false,
      label: button.label,
      value: context.strings.busy,
      excludeSemantics: true,
      child: AbsorbPointer(child: result),
    );
  }
}
