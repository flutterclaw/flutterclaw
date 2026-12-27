import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../controls/overlays/overlay.dart';
import '../../foundation/metrics.dart';
import 'completion.dart';
import 'completion_panel.dart';

/// Shows what fits the word at the caret above [child], and takes the arrow keys,
/// Enter, Tab and Escape while it does.
class Completing extends StatefulWidget {
  const Completing({
    required this.text,
    required this.focusNode,
    required this.complete,
    required this.onSend,
    required this.child,
    super.key,
  });

  final TextEditingController text;
  final FocusNode focusNode;
  final FcComplete? complete;

  /// Called after a command without arguments has been written.
  final VoidCallback onSend;
  final Widget child;

  @override
  State<Completing> createState() => CompletingState();
}

class CompletingState extends State<Completing> {
  final _portal = OverlayPortalController(debugLabel: 'Composer suggestions');
  FcCompletionQuery? _query;
  var _found = const <FcCompletion>[];
  var _selected = 0;

  /// Where the word begins for which the user has closed the list.
  int? _closedAt;
  var _asked = 0;

  bool get _isOpen => _portal.isShowing;

  @override
  void initState() {
    super.initState();
    widget.text.addListener(_onChange);
    widget.focusNode.addListener(_onChange);
  }

  @override
  void didUpdateWidget(Completing oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) {
      oldWidget.text.removeListener(_onChange);
      widget.text.addListener(_onChange);
    }
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_onChange);
      widget.focusNode.addListener(_onChange);
    }
  }

  @override
  void dispose() {
    widget.text.removeListener(_onChange);
    widget.focusNode.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    final complete = widget.complete;
    final query = complete == null || !widget.focusNode.hasFocus
        ? null
        : FcCompletionQuery.at(widget.text.value);
    if (query == null || query.range.start != _closedAt) _closedAt = null;
    if (query == null || _closedAt != null) {
      _asked++;
      _query = null;
      _show(const []);
      return;
    }
    if (query.kind == _query?.kind &&
        query.text == _query?.text &&
        query.range == _query?.range) {
      return;
    }
    _query = query;
    final ask = ++_asked;
    switch (complete!(query)) {
      case final Future<List<FcCompletion>> later:
        unawaited(
          later.then((found) {
            if (mounted && ask == _asked) _show(found);
          }),
        );
      case final found:
        _show(found);
    }
  }

  void _show(List<FcCompletion> found) {
    if (found.isEmpty && !_isOpen) return;
    setState(() {
      _found = found;
      _selected = 0;
    });
    found.isEmpty ? _portal.hide() : _portal.show();
  }

  void _choose(FcCompletion chosen) {
    final query = _query;
    if (query == null) return;
    final value = widget.text.value;
    final after = value.text.substring(query.range.end);
    final gap = after.startsWith(' ') || chosen.sends ? '' : ' ';
    final written =
        '${value.text.substring(0, query.range.start)}${chosen.insert}$gap';
    widget.text.value = TextEditingValue(
      text: '$written$after',
      selection: TextSelection.collapsed(
        offset: written.length + (after.startsWith(' ') ? 1 : 0),
      ),
    );
    if (chosen.sends && after.trim().isEmpty) {
      widget.onSend();
      return;
    }
    // A command that has been written completely fits itself.
    _closedAt = query.range.start;
    _onChange();
  }

  /// Returns whether the list has used the key.
  bool handle(KeyEvent event) {
    if (!_isOpen || event is KeyUpEvent) return false;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        setState(() => _selected = (_selected + 1) % _found.length);
      case LogicalKeyboardKey.arrowUp:
        setState(() => _selected = (_selected - 1) % _found.length);
      case LogicalKeyboardKey.tab:
        _choose(_found[_selected]);
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
        final chosen = _found[_selected];
        // It is written already: Enter sends it.
        if (widget.text.text.trim() == chosen.insert) return false;
        _choose(chosen);
      case LogicalKeyboardKey.escape:
        _closedAt = _query?.range.start;
        _onChange();
      default:
        return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) => OverlayPortal.overlayChildLayoutBuilder(
    controller: _portal,
    overlayChildBuilder: (_, info) {
      // The place of the composer in the overlay, which may be another one than
      // that of the page.
      final origin = MatrixUtils.transformPoint(
        info.childPaintTransform,
        Offset.zero,
      );
      final top = MediaQuery.viewPaddingOf(context).top + FcSpace.x2;
      final room = origin.dy - FcSpace.x2 - top;
      return Positioned(
        left: origin.dx,
        width: info.childSize.width,
        bottom: info.overlaySize.height - origin.dy + FcSpace.x2,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: room.clamp(0, 320)),
          child: Surroundings.of(context, Overlay.of(context)).wrap(
            TextFieldTapRegion(
              child: CompletionPanel(
                completions: _found,
                selected: _selected,
                onChoose: _choose,
              ),
            ),
          ),
        ),
      );
    },
    child: widget.child,
  );
}
