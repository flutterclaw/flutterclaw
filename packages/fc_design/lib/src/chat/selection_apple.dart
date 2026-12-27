import 'package:cupertino_ui/cupertino_ui.dart'
    show
        CupertinoAdaptiveTextSelectionToolbar,
        CupertinoTextMagnifier,
        cupertinoTextSelectionHandleControls;
import 'package:flutter/rendering.dart' show SelectedContent;
import 'package:flutter/widgets.dart';

/// Handles, menu and loupe of iOS for text that cannot be edited.
class AppleSelectableRegion extends StatelessWidget {
  const AppleSelectableRegion({
    required this.regionKey,
    required this.child,
    this.onSelectionChanged,
    super.key,
  });

  final GlobalKey<SelectableRegionState> regionKey;
  final ValueChanged<SelectedContent?>? onSelectionChanged;
  final Widget child;

  static final _magnifier = TextMagnifierConfiguration(
    magnifierBuilder: (context, controller, info) =>
        CupertinoTextMagnifier(controller: controller, magnifierInfo: info),
  );

  @override
  Widget build(BuildContext context) => SelectableRegion(
    key: regionKey,
    selectionControls: cupertinoTextSelectionHandleControls,
    magnifierConfiguration: _magnifier,
    onSelectionChanged: onSelectionChanged,
    contextMenuBuilder: (context, region) =>
        CupertinoAdaptiveTextSelectionToolbar.buttonItems(
          buttonItems: region.contextMenuButtonItems,
          anchors: region.contextMenuAnchors,
        ),
    child: child,
  );
}
