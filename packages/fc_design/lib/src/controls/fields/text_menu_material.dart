import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart'
    show AdaptiveTextSelectionToolbar, Theme;

import '../overlays/menu_material.dart';

/// The menu of a text on Android: Cut, Copy, Paste, and what other apps can do with
/// it. The library would give it the color of the page, where only its letters can be
/// seen in the dark.
class MaterialTextMenu extends StatelessWidget {
  const MaterialTextMenu({
    required this.text,
    required this.items,
    required this.anchors,
    super.key,
  });

  /// Where the text is. The menu itself lies above all pages and sheets.
  final BuildContext text;
  final List<ContextMenuButtonItem> items;
  final TextSelectionToolbarAnchors anchors;

  /// For a field. Stays the same function, or an open menu would be built again with
  /// every change around it.
  static Widget ofField(BuildContext context, EditableTextState field) =>
      MaterialTextMenu(
        text: field.context,
        items: field.contextMenuButtonItems,
        anchors: field.contextMenuAnchors,
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(text);
    return Theme(
      data: theme.copyWith(
        colorScheme: theme.colorScheme.copyWith(
          surface: MaterialFcMenu.groundOver(text),
        ),
      ),
      child: AdaptiveTextSelectionToolbar.buttonItems(
        buttonItems: items,
        anchors: anchors,
      ),
    );
  }
}
