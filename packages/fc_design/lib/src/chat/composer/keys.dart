import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'controller.dart';

/// What the keys of a hardware keyboard do while one writes.
class ComposerKeys extends StatefulWidget {
  const ComposerKeys({
    required this.controller,
    required this.enterSends,
    required this.complete,
    required this.onSend,
    required this.onStop,
    required this.child,
    super.key,
  });

  final FcComposerController controller;

  /// Otherwise Enter begins a line, and sends with Control or Command.
  final bool enterSends;

  /// Asked first: the list of commands and mentions, whether it took the key.
  final bool Function(KeyEvent event) complete;

  /// [after] the current work, or in the usual way.
  final void Function({required bool after}) onSend;

  /// For Escape. Null while nothing can be stopped.
  final VoidCallback? onStop;
  final Widget child;

  @override
  State<ComposerKeys> createState() => _ComposerKeysState();
}

class _ComposerKeysState extends State<ComposerKeys> {
  late final _node = FocusNode(
    debugLabel: 'Composer keys',
    canRequestFocus: false,
    skipTraversal: true,
    onKeyEvent: _onKey,
  );

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (!widget.controller.focusNode.hasFocus) return KeyEventResult.ignored;
    final composing = widget.controller.text.value.composing;
    // Enter ends the word that an input method is building.
    if (composing.isValid && !composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    if (widget.complete(event)) return KeyEventResult.handled;
    if (event.logicalKey == LogicalKeyboardKey.escape &&
        event is KeyDownEvent &&
        widget.onStop != null) {
      widget.onStop!();
      return KeyEventResult.handled;
    }
    final isEnter =
        event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter;
    final keyboard = HardwareKeyboard.instance;
    if (!isEnter || keyboard.isShiftPressed || keyboard.isAltPressed) {
      return KeyEventResult.ignored;
    }
    final hasModifier = keyboard.isControlPressed || keyboard.isMetaPressed;
    if (!widget.enterSends && !hasModifier) return KeyEventResult.ignored;
    if (event is KeyDownEvent) {
      widget.onSend(after: widget.enterSends && hasModifier);
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) =>
      Focus(focusNode: _node, child: widget.child);
}
