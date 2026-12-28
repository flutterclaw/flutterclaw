import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoAdaptiveTextSelectionToolbar;
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show AdaptiveTextSelectionToolbar;

import '../../foundation/theme.dart';

/// The menu that a long press on [field] opens. It is that of the platform, and also
/// offers to paste what is not text, which the platform does not know.
class PasteMenu extends StatefulWidget {
  const PasteMenu(this.field, {required this.paste, this.canPaste, super.key});

  final EditableTextState field;

  /// Pastes something else than text, or calls `asText`.
  final void Function(VoidCallback asText) paste;

  /// Whether something else than text was copied. Null where only text can be pasted.
  final Future<bool> Function()? canPaste;

  @override
  State<PasteMenu> createState() => _PasteMenuState();
}

class _PasteMenuState extends State<PasteMenu> {
  /// Nobody waits longer than this for a menu.
  static const _patience = Duration(milliseconds: 300);

  /// The words of iOS where the library has others.
  static const _wordsOfIos = {'hi': 'पेस्ट करें', 'ja': 'ペースト', 'nl': 'Plak'};

  /// Null until it is known. The menu waits for that, because it must not change
  /// under a finger.
  bool? _hasMore;

  @override
  void initState() {
    super.initState();
    if (widget.canPaste case final canPaste?) {
      unawaited(_look(canPaste));
    } else {
      _hasMore = false;
    }
  }

  Future<void> _look(Future<bool> Function() canPaste) async {
    final hasMore = await canPaste().timeout(_patience, onTimeout: () => false);
    if (mounted) setState(() => _hasMore = hasMore);
  }

  /// Stays the same function while the menu is open. For another one iOS would open
  /// it again.
  void _paste() {
    final field = widget.field;
    // The system closes its own menu, and expects it to be there until then.
    if (!SystemContextMenu.isSupportedByField(field)) field.hideToolbar(false);
    widget.paste(
      () => unawaited(field.pasteText(SelectionChangedCause.toolbar)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasMore = _hasMore;
    if (hasMore == null) return const SizedBox.shrink();
    final field = widget.field;
    if (SystemContextMenu.isSupportedByField(field)) {
      return SystemContextMenu.editableText(
        editableTextState: field,
        items: hasMore ? _itemsOfIos(context) : null,
      );
    }
    final items = widget.canPaste == null
        ? field.contextMenuButtonItems
        : _items(hasMore: hasMore);
    final anchors = field.contextMenuAnchors;
    return context.fc.isApple
        ? CupertinoAdaptiveTextSelectionToolbar.buttonItems(
            buttonItems: items,
            anchors: anchors,
          )
        : AdaptiveTextSelectionToolbar.buttonItems(
            buttonItems: items,
            anchors: anchors,
          );
  }

  List<ContextMenuButtonItem> _items({required bool hasMore}) {
    final items = widget.field.contextMenuButtonItems;
    final paste = items.indexWhere(
      (item) => item.kind == ContextMenuButtonKind.paste,
    );
    if (paste >= 0) {
      // Android describes a document of plain text like a text.
      items[paste] = items[paste].copyWith(onPressed: _paste);
    } else if (hasMore) {
      final copy = items.lastIndexWhere(
        (item) =>
            item.kind == ContextMenuButtonKind.cut ||
            item.kind == ContextMenuButtonKind.copy,
      );
      items.insert(
        copy + 1,
        ContextMenuButtonItem(
          kind: ContextMenuButtonKind.paste,
          onPressed: _paste,
        ),
      );
    }
    return items;
  }

  /// With an item of ours in place of that of the system, which pastes only text.
  List<IOSSystemContextMenuItem> _itemsOfIos(BuildContext context) {
    final items = SystemContextMenu.getDefaultItems(widget.field)
      ..removeWhere((item) => item is IOSSystemContextMenuItemPaste);
    final copy = items.lastIndexWhere(
      (item) =>
          item is IOSSystemContextMenuItemCut ||
          item is IOSSystemContextMenuItemCopy,
    );
    final word =
        _wordsOfIos[Localizations.localeOf(context).languageCode] ??
        WidgetsLocalizations.of(context).pasteButtonLabel;
    return items..insert(
      copy + 1,
      IOSSystemContextMenuItemCustom(title: word, onPressed: _paste),
    );
  }
}
