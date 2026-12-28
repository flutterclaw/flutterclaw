import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../foundation/theme.dart';
import 'selection_apple.dart';
import 'selection_material.dart';

/// Lets the user select text across all paragraphs below it.
///
/// A finger must be able to open the menu of a message with a long press, so
/// touch selects only while [selecting]: that is what "Select text" in the menu
/// turns on, with everything selected at first. A mouse can always select.
class FcSelectable extends StatefulWidget {
  const FcSelectable({
    required this.child,
    this.selecting = false,
    this.onDone,
    super.key,
  });

  final Widget child;
  final bool selecting;

  /// The user tapped somewhere else or gave up the selection. The parent then
  /// takes [selecting] back.
  final VoidCallback? onDone;

  @override
  State<FcSelectable> createState() => _FcSelectableState();
}

class _FcSelectableState extends State<FcSelectable> {
  final _region = GlobalKey<SelectableRegionState>();

  // Keeps the state of the content when the region around it comes and goes.
  final _content = GlobalKey();
  final _paragraphs = _ParagraphSelection();
  final _mouse = RendererBinding.instance.mouseTracker;
  late bool _hasMouse = _mouse.mouseIsConnected;
  var _hadSelection = false;

  @override
  void initState() {
    super.initState();
    _mouse.addListener(_onMouse);
    if (widget.selecting) _selectAll();
  }

  @override
  void didUpdateWidget(FcSelectable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selecting && !oldWidget.selecting) _selectAll();
  }

  @override
  void dispose() {
    _mouse.removeListener(_onMouse);
    _paragraphs.dispose();
    super.dispose();
  }

  void _onMouse() {
    if (_hasMouse != _mouse.mouseIsConnected && mounted) {
      setState(() => _hasMouse = _mouse.mouseIsConnected);
    }
  }

  void _selectAll() {
    _hadSelection = false;
    // Without a mouse the region is new, and at the end of its first frame the
    // paragraphs only tell it that they are there.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      WidgetsBinding.instance
        ..addPostFrameCallback((_) {
          if (mounted && widget.selecting) {
            _region.currentState?.selectAll(SelectionChangedCause.toolbar);
          }
        })
        ..scheduleFrame();
    });
  }

  void _onSelection(SelectedContent? content) {
    if (content != null) {
      _hadSelection = true;
    } else if (widget.selecting && _hadSelection) {
      widget.onDone?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final content = KeyedSubtree(key: _content, child: widget.child);
    if (!widget.selecting && !_hasMouse) return content;
    final inner = SelectionContainer(delegate: _paragraphs, child: content);
    final region = context.fc.isApple
        ? AppleSelectableRegion(
            regionKey: _region,
            onSelectionChanged: _onSelection,
            child: inner,
          )
        : MaterialSelectableRegion(
            regionKey: _region,
            onSelectionChanged: _onSelection,
            child: inner,
          );
    return TapRegion(
      // Flutter puts the handles and the menu into this group.
      groupId: SelectableRegion,
      onTapOutside: widget.selecting ? (_) => widget.onDone?.call() : null,
      child: region,
    );
  }
}

/// Puts line breaks between what was selected in different paragraphs, and tabs
/// between the cells of a table. Flutter glues them together. The marks that keep
/// code in its order would break a command that is pasted somewhere else.
class _ParagraphSelection extends StaticSelectionContainerDelegate {
  static final _marks = RegExp('[\u2066-\u2069]');

  @override
  SelectedContent? getSelectedContent() {
    final text = StringBuffer();
    Rect? last;
    for (final part in selectables) {
      final content = part.getSelectedContent();
      if (content == null || content.plainText.isEmpty) continue;
      final rect = MatrixUtils.transformRect(
        part.getTransformTo(null),
        Offset.zero & part.size,
      );
      if (last != null) {
        final sameLine =
            rect.top < last.bottom - 1 && last.top < rect.bottom - 1;
        // Code is set in pieces that touch each other.
        final touches = (rect.top - last.bottom).abs() < 1;
        text.write(sameLine ? '\t' : (touches ? '\n' : '\n\n'));
      }
      text.write(content.plainText);
      last = rect;
    }
    return text.isEmpty
        ? null
        : SelectedContent(plainText: '$text'.replaceAll(_marks, ''));
  }
}
