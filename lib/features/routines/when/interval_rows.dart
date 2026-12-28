import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';
import '../schedule/draft.dart';
import '../schedule_words.dart';
import 'day_buttons.dart';
import 'value_sheet.dart';

/// Every so many minutes, hours, days or weeks. The short ones can be kept to
/// some hours and days.
///
/// [count] is the field with the number, and [error] what is wrong with it.
List<Widget> intervalRows(
  BuildContext context, {
  required ScheduleDraft Function() latest,
  required ValueChanged<ScheduleDraft> onChanged,
  required TextEditingController count,
  required String? error,
}) {
  void change(ScheduleDraft Function(ScheduleDraft now) next) =>
      onChanged(next(latest()));
  void within(HourWindow Function(HourWindow now) next) => change(
    (now) => switch (now.window) {
      final window? => now.copyWith(window: () => next(window)),
      // Switched off while the sheet was open.
      null => now,
    },
  );
  final words = context.words;
  final draft = latest();
  final window = draft.window;
  return [
    FcFieldRow(
      label: words.routinesEvery,
      controller: count,
      keyboardType: TextInputType.number,
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(5),
      ],
      isValue: true,
      error: error,
      onChanged: (value) =>
          change((now) => now.copyWith(count: int.tryParse(value) ?? 0)),
    ),
    _unit(
      context,
      draft.unit,
      draft.count,
      (unit) => change((now) => now.copyWith(unit: unit)),
    ),
    if (draft.unit.isShort) ...[
      DayButtons(
        title: words.routinesDaysToo,
        label: words.routinesDays,
        chosen: draft.intervalDays,
        onChanged: (days) => change((now) => now.copyWith(intervalDays: days)),
      ),
      FcSwitchRow(
        title: words.routinesOnlyHours,
        value: window != null,
        onChanged: (value) => change(
          (now) => now.copyWith(
            window: () => value ? const HourWindow(9, 18) : null,
          ),
        ),
      ),
      if (window != null) ...[
        _hour(
          context,
          title: words.routinesFrom,
          hour: window.from,
          hours: [for (var hour = 0; hour < 24; hour++) hour],
          onChosen: (hour) => within((now) => HourWindow(hour, now.until)),
        ),
        _hour(
          context,
          title: words.routinesUntil,
          hour: window.until,
          hours: [for (var hour = 1; hour <= 24; hour++) hour],
          onChosen: (hour) => within((now) => HourWindow(now.from, hour)),
        ),
      ],
    ],
  ];
}

Widget _unit(
  BuildContext context,
  IntervalUnit chosen,
  int count,
  ValueChanged<IntervalUnit> onChosen,
) {
  final words = context.words;
  String name(IntervalUnit unit) => switch (unit) {
    IntervalUnit.minutes => words.routinesMinutes(count),
    IntervalUnit.hours => words.routinesHours(count),
    IntervalUnit.days => words.routinesDaysUnit(count),
    IntervalUnit.weeks => words.routinesWeeks(count),
  };
  return FcMenu(
    actions: [
      for (final unit in IntervalUnit.values)
        FcAction(
          label: name(unit),
          selected: unit == chosen,
          onSelected: () => onChosen(unit),
        ),
    ],
    builder: (context, open) => FcRow(
      title: words.routinesUnit,
      value: name(chosen),
      trailing: FcIconView(FcIcon.unfold, color: context.colors.textSecondary),
      disclosure: false,
      onTap: open,
    ),
  );
}

Widget _hour(
  BuildContext context, {
  required String title,
  required int hour,
  required List<int> hours,
  required ValueChanged<int> onChosen,
}) {
  final words = context.words;
  final when = When.of(context);
  String said(int hour) => words.clock(when, hour % 24, 0);
  return FcRow(
    title: title,
    value: said(hour),
    onTap: () async {
      final chosen = await chooseValue(
        context,
        title: title,
        values: hours,
        label: said,
        chosen: hour,
      );
      if (chosen != null) onChosen(chosen);
    },
  );
}
