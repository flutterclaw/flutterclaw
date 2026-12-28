import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart'
    show TimeOfDay, showDatePicker, showTimePicker;

import '../focus_mark.dart';
import 'pickers.dart';

Future<DateTime?> pickMaterialDate(
  BuildContext context,
  DateTime initial, {
  required DateTime first,
  required DateTime last,
  required String? title,
}) => showDatePicker(
  context: context,
  initialDate: initial,
  firstDate: first,
  lastDate: last,
  helpText: title,
  builder: _marked,
);

Future<FcTime?> pickMaterialTime(
  BuildContext context,
  FcTime initial, {
  required String? title,
}) async {
  final chosen = await showTimePicker(
    context: context,
    initialTime: TimeOfDay(hour: initial.hour, minute: initial.minute),
    helpText: title,
    builder: _marked,
  );
  return chosen == null ? null : FcTime(chosen.hour, chosen.minute);
}

/// The controls in these dialogs are not ours, so one mark goes to all of them.
Widget _marked(BuildContext context, Widget? child) =>
    FocusMark(followsScrolling: true, child: child!);
