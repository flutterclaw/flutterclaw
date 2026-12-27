import 'package:flutter/widgets.dart';

import '../../app/native/native_dialogs.dart';
import '../../app/strings.dart';
import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import '../action.dart';
import '../lists/row.dart';
import '../lists/section.dart';
import 'dialog_apple.dart';
import 'dialog_route.dart';
import 'overlay.dart';
import 'sheet.dart';

/// Lets the user choose one of [actions]. Null if the sheet was closed.
Future<FcAction?> pickAction(
  BuildContext context, {
  required String? title,
  required List<FcAction> actions,
}) async {
  if (!context.fc.isApple) {
    return showFcSheet<FcAction>(
      context,
      title: title,
      scrolls: false,
      builder: (context) => _MaterialActions(actions),
    );
  }
  final buttons = [
    for (final action in actions)
      FcNativeButton(
        action.label,
        role: action.destructive
            ? FcNativeButtonRole.destructive
            : FcNativeButtonRole.normal,
        enabled: action.enabled,
      ),
    FcNativeButton(context.strings.cancel, role: FcNativeButtonRole.cancel),
  ];
  final int? index;
  if (FcNativeDialogs.isAvailable) {
    index = await FcNativeDialogs.actions(
      title: title,
      buttons: buttons,
      anchor: FcNativeDialogs.anchorOf(context),
    );
  } else {
    final navigator = Navigator.of(context, rootNavigator: true);
    final answer = await navigator.push(
      DialogRoute(
        content: DialogContent(title: title ?? '', buttons: buttons),
        fc: context.fc,
        closeLabel: context.strings.close,
        surroundings: Surroundings.of(context, navigator),
        builder: (content) => AppleActionSheet(content),
      ),
    );
    index = answer?.index;
  }
  return index == null || index >= actions.length ? null : actions[index];
}

class _MaterialActions extends StatelessWidget {
  const _MaterialActions(this.actions);

  final List<FcAction> actions;

  @override
  Widget build(BuildContext context) {
    final sections = <List<FcAction>>[];
    int? section;
    for (final action in actions) {
      if (sections.isEmpty || action.section != section) sections.add([]);
      section = action.section;
      sections.last.add(action);
    }
    return SingleChildScrollView(
      primary: false,
      padding: EdgeInsets.only(
        bottom: MediaQuery.paddingOf(context).bottom + FcSpace.x4,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final section in sections)
            FcSection(
              children: [
                for (final action in section)
                  FcRow(
                    title: action.label,
                    subtitle: action.subtitle,
                    icon: action.icon,
                    destructive: action.destructive,
                    selected: action.selected,
                    enabled: action.enabled,
                    onTap: () => Navigator.pop(context, action),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
