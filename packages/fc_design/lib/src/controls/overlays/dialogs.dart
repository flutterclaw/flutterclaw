import 'package:flutter/widgets.dart';

import '../../app/native/native_dialogs.dart';
import '../../app/strings.dart';
import '../../foundation/theme.dart';
import '../action.dart';
import 'action_sheet.dart';
import 'dialog_route.dart';
import 'overlay.dart';

/// Asks before something that matters. True if the user chose [confirm], false on
/// [cancel], a tap outside or Back.
///
/// [confirm] is a verb, "Delete". [cancel] defaults to the word of the app.
Future<bool> showFcConfirm(
  BuildContext context, {
  required String title,
  required String confirm,
  String? message,
  String? cancel,
  bool destructive = false,
}) async {
  final answer = await _ask(
    context,
    DialogContent(
      title: title,
      message: message,
      buttons: [
        FcNativeButton(
          cancel ?? context.strings.cancel,
          role: FcNativeButtonRole.cancel,
        ),
        FcNativeButton(
          confirm,
          role: destructive
              ? FcNativeButtonRole.destructive
              : FcNativeButtonRole.normal,
          // Return must not delete anything.
          preferred: !destructive,
        ),
      ],
    ),
  );
  return answer?.index == 1;
}

/// Tells something the user must know before going on. For anything less use
/// `showFcNotice`.
Future<void> showFcAlert(
  BuildContext context, {
  required String title,
  String? message,
}) => _ask(
  context,
  DialogContent(
    title: title,
    message: message,
    buttons: [FcNativeButton(context.strings.ok, preferred: true)],
  ),
);

/// Asks for one line of text. Null if the user cancelled. It cannot be confirmed
/// while it is empty.
Future<String?> showFcPrompt(
  BuildContext context, {
  required String title,
  required String confirm,
  String? message,
  String? initial,
  String? hint,
  bool secret = false,
}) async {
  final answer = await _ask(
    context,
    DialogContent(
      title: title,
      message: message,
      buttons: [
        FcNativeButton(context.strings.cancel, role: FcNativeButtonRole.cancel),
        FcNativeButton(confirm, preferred: true),
      ],
      field: FcNativeField(
        text: initial ?? '',
        hint: hint ?? '',
        secret: secret,
      ),
    ),
  );
  return answer?.index == 1 ? answer!.text : null;
}

/// The system's alert on iOS, ours otherwise.
Future<FcNativeAnswer?> _ask(BuildContext context, DialogContent content) {
  if (context.fc.isApple && FcNativeDialogs.canShowFor(context)) {
    return FcNativeDialogs.alert(
      title: content.title,
      message: content.message,
      buttons: content.buttons,
      field: content.field,
    );
  }
  final navigator = Navigator.of(context, rootNavigator: true);
  return navigator.push(
    DialogRoute(
      content: content,
      fc: context.fc,
      closeLabel: context.strings.close,
      surroundings: Surroundings.of(context, navigator),
    ),
  );
}

/// A choice of actions about one thing. Runs [FcAction.onSelected] after the sheet
/// has closed and returns [FcAction.value], or null if nothing was chosen.
///
/// On iOS it grows out of [context], so pass that of the control that opens it.
/// The actions have no [FcAction.children]; use a menu for those.
Future<T?> showFcActions<T>(
  BuildContext context, {
  required List<FcAction> actions,
  String? title,
}) async {
  assert(
    actions.every((action) => action.children.isEmpty),
    'An action sheet has no submenus',
  );
  if (actions.isEmpty) return null;
  final chosen = await pickAction(context, title: title, actions: actions);
  if (chosen == null) return null;
  chosen.onSelected?.call();
  return chosen.value as T?;
}
