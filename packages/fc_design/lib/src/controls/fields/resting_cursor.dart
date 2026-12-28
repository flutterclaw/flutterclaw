import 'dart:async';

import 'package:flutter/widgets.dart';

/// Lets the cursor of a field stand still once nobody has typed for a while.
///
/// Every blink is a picture, and the soft one of iOS is one in every frame. A chat
/// with an open keyboard may lie on the table for an hour.
class RestingCursor extends StatefulWidget {
  const RestingCursor({
    required this.controller,
    required this.focusNode,
    required this.child,
    super.key,
  });

  /// How long it blinks after the last letter.
  static const patience = Duration(seconds: 10);

  final TextEditingController controller;
  final FocusNode focusNode;

  /// The field.
  final Widget child;

  @override
  State<RestingCursor> createState() => _RestingCursorState();
}

class _RestingCursorState extends State<RestingCursor> {
  /// The field whose cursor stands still. Only one has the keyboard.
  static _RestingCursorState? _resting;

  Timer? _patience;

  /// A field asks whether it may blink only when it begins to, which it does after
  /// its animations have been off for a frame.
  var _begins = false;

  @override
  void initState() {
    super.initState();
    _listenTo(widget);
    _onUse();
  }

  @override
  void didUpdateWidget(RestingCursor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller == widget.controller &&
        oldWidget.focusNode == widget.focusNode) {
      return;
    }
    _leave(oldWidget);
    _listenTo(widget);
    _onUse();
  }

  @override
  void dispose() {
    _patience?.cancel();
    _leave(widget);
    if (_resting == this) _put(null);
    super.dispose();
  }

  void _listenTo(RestingCursor widget) {
    widget.controller.addListener(_onUse);
    widget.focusNode.addListener(_onUse);
  }

  void _leave(RestingCursor widget) {
    widget.controller.removeListener(_onUse);
    widget.focusNode.removeListener(_onUse);
  }

  /// The text, the place of the cursor or the focus has changed.
  void _onUse() {
    _patience?.cancel();
    final hasKeyboard = widget.focusNode.hasFocus;
    final resting = _resting;
    if (resting != null && (resting == this || hasKeyboard)) {
      _put(null);
      resting._beginAgain();
    }
    if (!hasKeyboard) return;
    _patience = Timer(RestingCursor.patience, () {
      _put(this);
      _beginAgain();
    });
  }

  static void _put(_RestingCursorState? resting) {
    _resting = resting;
    // Made for tests, but there is no other way to a cursor that stands still.
    EditableText.debugDeterministicCursor = resting != null;
  }

  void _beginAgain() {
    // A text can also change while the page is being built.
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => _begin(true))
      ..ensureVisualUpdate();
  }

  void _begin(bool begins) {
    if (!mounted || begins == _begins) return;
    setState(() => _begins = begins);
    if (begins) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _begin(false));
    }
  }

  @override
  Widget build(BuildContext context) =>
      TickerMode(enabled: !_begins, child: widget.child);
}
