import 'package:flutter/rendering.dart' show SelectedContent;
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart'
    show
        AdaptiveTextSelectionToolbar,
        TextMagnifier,
        materialTextSelectionHandleControls;

/// Handles, menu and loupe of Android for text that cannot be edited.
class MaterialSelectableRegion extends StatelessWidget {
  const MaterialSelectableRegion({
    required this.regionKey,
    required this.child,
    this.onSelectionChanged,
    super.key,
  });

  final GlobalKey<SelectableRegionState> regionKey;
  final ValueChanged<SelectedContent?>? onSelectionChanged;
  final Widget child;

  @override
  Widget build(BuildContext context) => SelectableRegion(
    key: regionKey,
    selectionControls: materialTextSelectionHandleControls,
    magnifierConfiguration: TextMagnifier.adaptiveMagnifierConfiguration,
    onSelectionChanged: onSelectionChanged,
    contextMenuBuilder: (context, region) =>
        AdaptiveTextSelectionToolbar.selectableRegion(
          selectableRegionState: region,
        ),
    child: child,
  );
}
