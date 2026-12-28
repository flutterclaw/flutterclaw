import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoDatePicker, CupertinoDatePickerMode;
import 'package:flutter/widgets.dart';

import '../../app/bar_item.dart';
import '../../app/strings.dart';
import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import 'pickers.dart';
import 'sheet.dart';
import 'wheel_keys.dart';

Future<DateTime?> pickAppleDate(
  BuildContext context,
  DateTime initial, {
  required DateTime first,
  required DateTime last,
  required String? title,
}) => _pick(
  context,
  title: title,
  initial: initial,
  wheels: (onChanged) => CupertinoDatePicker(
    mode: CupertinoDatePickerMode.date,
    initialDateTime: initial,
    minimumDate: first,
    maximumDate: last,
    minimumYear: first.year,
    maximumYear: last.year,
    onDateTimeChanged: onChanged,
  ),
);

Future<FcTime?> pickAppleTime(
  BuildContext context,
  FcTime initial, {
  required String? title,
}) async {
  // A day without a change of the clock.
  final day = DateTime(2026, 1, 15, initial.hour, initial.minute);
  final chosen = await _pick(
    context,
    title: title,
    initial: day,
    wheels: (onChanged) => CupertinoDatePicker(
      mode: CupertinoDatePickerMode.time,
      initialDateTime: day,
      use24hFormat: MediaQuery.alwaysUse24HourFormatOf(context),
      onDateTimeChanged: onChanged,
    ),
  );
  return chosen == null ? null : FcTime.of(chosen);
}

/// The wheels in a sheet, whose check mark takes over what they show.
Future<DateTime?> _pick(
  BuildContext context, {
  required String? title,
  required DateTime initial,
  required Widget Function(ValueChanged<DateTime> onChanged) wheels,
}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  var shown = initial;
  return showFcSheet<DateTime>(
    context,
    title: title,
    scrolls: false,
    items: [
      FcBarItem(
        id: 'done',
        label: context.strings.done,
        icon: FcIcon.check,
        prominent: true,
        onPressed: () => navigator.pop(shown),
      ),
    ],
    builder: (context) => Padding(
      padding: EdgeInsets.fromLTRB(
        FcSpace.x4,
        0,
        FcSpace.x4,
        MediaQuery.paddingOf(context).bottom + FcSpace.x4,
      ),
      child: SizedBox(
        // The height of the system's wheels, which do not follow the text size.
        height: 216,
        child: WheelKeys(child: wheels((value) => shown = value)),
      ),
    ),
  );
}
