import 'package:flutter/widgets.dart';

import '../foundation/theme.dart';

/// What the user is doing with a control right now.
typedef PressState = ({bool pressed, bool hovered, bool focused});

/// Taps, long presses, pointer and keyboard for controls that Flutter draws on
/// iOS. Android uses ink instead.
///
/// Says nothing to screen readers: the control around it knows its role.
class Pressable extends StatefulWidget {
  const Pressable({
    required this.builder,
    this.onTap,
    this.onLongPress,
    this.focusNode,
    this.autofocus = false,
    this.canRequestFocus = true,
    super.key,
  });

  /// Null together with [onLongPress] disables it.
  final VoidCallback? onTap;

  final VoidCallback? onLongPress;
  final FocusNode? focusNode;
  final bool autofocus;

  /// Off for a second target that does what the first one does.
  final bool canRequestFocus;

  final Widget Function(BuildContext context, PressState state) builder;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  var _pressed = false;
  var _hovered = false;
  var _focused = false;

  late final _actions = <Type, Action<Intent>>{
    ActivateIntent: CallbackAction<ActivateIntent>(
      onInvoke: (_) => widget.onTap?.call(),
    ),
    ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
      onInvoke: (_) => widget.onTap?.call(),
    ),
  };

  void _press(bool value) {
    if (_pressed != value && mounted) setState(() => _pressed = value);
  }

  @override
  void didUpdateWidget(Pressable oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Disabled while the finger is on it: no end of the gesture arrives.
    if (widget.onTap == null && widget.onLongPress == null) _pressed = false;
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null || widget.onLongPress != null;
    return FocusableActionDetector(
      enabled: enabled,
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      descendantsAreFocusable: true,
      actions: _actions,
      mouseCursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
      onShowFocusHighlight: (value) => setState(() => _focused = value),
      onShowHoverHighlight: (value) => setState(() => _hovered = value),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTapDown: enabled ? (_) => _press(true) : null,
        onTapUp: enabled ? (_) => _press(false) : null,
        onTapCancel: enabled ? () => _press(false) : null,
        onTap: widget.onTap,
        onLongPress: widget.onLongPress == null
            ? null
            : () {
                _press(false);
                widget.onLongPress!();
              },
        child: Builder(
          builder: (context) => widget.builder(context, (
            pressed: _pressed,
            hovered: _hovered,
            // Not for a button inside of it, which has a ring of its own.
            focused: _focused && Focus.of(context).hasPrimaryFocus,
          )),
        ),
      ),
    );
  }
}

/// The ring around a control that has the keyboard focus on iOS.
class FocusRing extends StatelessWidget {
  const FocusRing({
    required this.visible,
    required this.radius,
    required this.child,
    super.key,
  });

  final bool visible;
  final double radius;
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    position: DecorationPosition.foreground,
    // Always there: with another widget above it [child] would begin anew, and a
    // button inside of it would lose the focus.
    decoration: visible
        ? ShapeDecoration(
            shape: context.fc.shape.rounded(
              radius,
              side: BorderSide(
                color: context.colors.accent,
                width: 3,
                strokeAlign: BorderSide.strokeAlignOutside,
              ),
            ),
          )
        : const ShapeDecoration(shape: RoundedRectangleBorder()),
    child: child,
  );
}
