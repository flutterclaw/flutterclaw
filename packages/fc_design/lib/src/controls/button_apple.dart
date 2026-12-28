import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../app/strings.dart';
import '../foundation/icons.dart';
import '../foundation/metrics.dart';
import '../foundation/motion.dart';
import '../foundation/palette.dart';
import '../foundation/theme.dart';
import '../material/motion.dart';
import 'button.dart';
import 'feedback/spinner.dart';
import 'pressable.dart';

/// The background and the content of a button in one of its looks.
({Color? fill, Color ink}) _looks(
  BuildContext context, {
  required FcButtonKind kind,
  required bool enabled,
  bool destructive = false,
  HueColors? tint,
}) {
  final colors = context.colors;
  if (!enabled) {
    return (
      fill: kind == FcButtonKind.plain ? null : colors.fill,
      ink: colors.textTertiary,
    );
  }
  if (destructive) {
    final tone = colors.tone(FcTone.danger);
    return switch (kind) {
      FcButtonKind.primary => (fill: tone.solid, ink: tone.onSolid),
      FcButtonKind.secondary => (fill: tone.container, ink: tone.onContainer),
      FcButtonKind.plain => (fill: null, ink: tone.ink),
    };
  }
  return switch (kind) {
    FcButtonKind.primary => (
      fill: tint?.solid ?? colors.accent,
      ink: tint?.onSolid ?? colors.onAccent,
    ),
    FcButtonKind.secondary => (
      fill: tint?.container ?? colors.accentContainer,
      ink: tint?.onContainer ?? colors.onAccentContainer,
    ),
    FcButtonKind.plain => (fill: null, ink: tint?.solid ?? colors.accent),
  };
}

/// A capsule that gives way a little under the finger.
class AppleButton extends StatelessWidget {
  const AppleButton(this.button, {super.key});

  final FcButton button;

  static double _height(FcButton button) => switch (button.size) {
    FcButtonSize.small => 28,
    // A wide one that is lower than its target looks like a line.
    FcButtonSize.regular => button.expand ? 44 : 34,
    FcButtonSize.large => 50,
  };

  /// Above and below the words. It only counts once they are larger than usual or
  /// in two lines, where they would touch the edge.
  static double _air(FcButton button) => switch (button.size) {
    FcButtonSize.small => 4,
    FcButtonSize.regular => button.expand ? 9 : 6,
    FcButtonSize.large => 11,
  };

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final FcButton(:size, :kind, :busy, :icon) = button;
    final enabled = button.onPressed != null;
    final looks = _looks(
      context,
      kind: kind,
      enabled: enabled,
      destructive: button.destructive,
      tint: button.tint,
    );
    final style = switch (size) {
      FcButtonSize.small => fc.type.callout.copyWith(
        fontWeight: fc.type.button.fontWeight,
      ),
      _ => fc.type.button,
    }.copyWith(color: looks.ink);
    // Half a line of a narrow button is worth more than its padding.
    final roomy = MediaQuery.textScalerOf(context).scale(10) < 15;
    // Text and symbol grow together.
    final symbol =
        MediaQuery.textScalerOf(context).scale(style.fontSize!) * 1.1;

    Widget content = Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      spacing: 6,
      children: [
        if (icon != null) FcIconView(icon, size: symbol, color: looks.ink),
        Flexible(
          child: Text(
            button.label,
            style: style,
            textAlign: TextAlign.center,
            // Two lines rather than half a word.
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
    if (busy) {
      content = Stack(
        alignment: Alignment.center,
        children: [
          Visibility.maintain(visible: false, child: content),
          FcSpinner(color: looks.ink),
        ],
      );
    }

    return Semantics(
      container: true,
      button: true,
      enabled: enabled && !busy,
      label: button.label,
      value: busy ? context.strings.busy : null,
      onTap: enabled && !busy ? button.onPressed : null,
      excludeSemantics: true,
      child: Pressable(
        onTap: busy ? null : button.onPressed,
        focusNode: button.focusNode,
        autofocus: button.autofocus,
        builder: (context, state) => ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: fc.target,
            minWidth: button.expand ? double.infinity : fc.target,
          ),
          child: Center(
            widthFactor: button.expand ? null : 1,
            heightFactor: 1,
            child: _Give(
              pressed: state.pressed,
              child: FocusRing(
                visible: state.focused,
                radius: 100,
                child: _Fill(
                  color: looks.fill,
                  pressed: state.pressed,
                  hovered: state.hovered,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: _height(button),
                      minWidth: button.expand ? double.infinity : 0,
                    ),
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: switch ((kind, size)) {
                          (FcButtonKind.plain, _) => FcSpace.x2,
                          (_, FcButtonSize.small) => FcSpace.x3,
                          (_, FcButtonSize.regular) => FcSpace.x4,
                          (_, FcButtonSize.large) =>
                            roomy ? FcSpace.x5 : FcSpace.x3,
                        },
                        vertical: _air(button),
                      ),
                      child: Center(
                        widthFactor: 1,
                        heightFactor: 1,
                        child: content,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A symbol in a circle, or without one.
class AppleIconButton extends StatelessWidget {
  const AppleIconButton(this.button, {this.onTap, this.onLongPress, super.key});

  final FcIconButton button;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final FcIconButton(:size, :kind, :selected, :busy) = button;
    final enabled = onTap != null || busy;
    final looks = _looks(
      context,
      // On is filled, off is quiet.
      kind: selected && kind != FcButtonKind.primary
          ? FcButtonKind.secondary
          : kind,
      enabled: enabled,
      tint: button.tint,
    );
    final ink = button.quiet && enabled && !selected
        ? context.colors.textSecondary
        : looks.ink;
    // It grows with the text around it as far as its target allows, so that the
    // layout stays the same.
    final scale = MediaQuery.textScalerOf(context)
        .clamp(minScaleFactor: 1, maxScaleFactor: 1.4);
    final diameter = switch (size) {
      FcButtonSize.small => math.min(scale.scale(30), fc.target),
      FcButtonSize.regular => math.min(scale.scale(36), fc.target),
      FcButtonSize.large => 50.0,
    };
    final symbol = scale.scale(switch (size) {
      FcButtonSize.small => 16,
      FcButtonSize.regular => kind == FcButtonKind.plain ? 22 : 18,
      FcButtonSize.large => 24,
    });
    return Semantics(
      container: true,
      button: true,
      enabled: onTap != null,
      selected: selected ? true : null,
      label: button.label,
      value: busy ? context.strings.busy : null,
      onTap: onTap,
      onLongPress: onLongPress,
      child: Pressable(
        onTap: onTap,
        onLongPress: onLongPress,
        builder: (context, state) => SizedBox.square(
          dimension: diameter > fc.target ? diameter : fc.target,
          child: Center(
            child: _Give(
              pressed: state.pressed,
              child: FocusRing(
                visible: state.focused,
                radius: 100,
                child: _Fill(
                  color: looks.fill,
                  pressed: state.pressed,
                  hovered: state.hovered,
                  child: SizedBox.square(
                    dimension: diameter,
                    child: Center(
                      child: busy
                          ? FcSpinner(size: symbol, color: ink)
                          : FcIconView(button.icon, size: symbol, color: ink),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Shrinks a little while pressed.
class _Give extends StatelessWidget {
  const _Give({required this.pressed, required this.child});

  final bool pressed;
  final Widget child;

  @override
  Widget build(BuildContext context) => SpringBuilder(
    value: pressed ? 0.965 : 1,
    builder: (context, scale, child) => Transform.scale(
      scale: scale,
      // At rest text must not be resampled.
      filterQuality: null,
      child: child,
    ),
    child: child,
  );
}

/// The capsule, darker under the finger. Without a color only the content reacts.
class _Fill extends StatelessWidget {
  const _Fill({
    required this.color,
    required this.pressed,
    required this.hovered,
    required this.child,
  });

  final Color? color;
  final bool pressed;
  final bool hovered;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final duration = pressed ? Duration.zero : fc.motion.duration(FcMove.fade);
    final fill = color;
    if (fill == null) {
      return AnimatedOpacity(
        opacity: pressed ? 0.35 : 1,
        duration: duration,
        child: hovered && !pressed
            ? DecoratedBox(
                decoration: ShapeDecoration(
                  color: fc.colors.fill,
                  shape: const StadiumBorder(),
                ),
                child: child,
              )
            : child,
      );
    }
    return AnimatedContainer(
      duration: duration,
      decoration: ShapeDecoration(
        color: pressed
            ? Color.alphaBlend(fc.colors.pressed, fill)
            : hovered
            ? Color.lerp(fill, Color.alphaBlend(fc.colors.pressed, fill), 0.5)
            : fill,
        shape: const StadiumBorder(),
      ),
      child: child,
    );
  }
}
