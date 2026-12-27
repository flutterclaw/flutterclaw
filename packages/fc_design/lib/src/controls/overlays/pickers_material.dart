import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart'
    show TimeOfDay, showDatePicker, showTimePicker;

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
  );
  return chosen == null ? null : FcTime(chosen.hour, chosen.minute);
}
