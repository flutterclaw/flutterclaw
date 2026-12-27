import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';
import '../schedule/draft.dart';
import '../schedule_words.dart';
import 'value_sheet.dart';

/// The one day, or the day of every year.
class DateRow extends StatelessWidget {
  const DateRow({
    required this.latest,
    required this.onChanged,
    required this.now,
    super.key,
  });

  final ScheduleDraft Function() latest;
  final ValueChanged<ScheduleDraft> onChanged;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final draft = latest();
    final date = draft.date;
    return FcRow(
      title: words.routinesDate,
      value: draft.kind == RepeatKind.yearly
          ? words.dayOfYear(date.month, date.day)
          : When.of(context).day(date),
      onTap: () async {
        final today = DateTime(now.year, now.month, now.day);
        final last = DateTime(today.year + 5, today.month, today.day);
        final chosen = await showFcDatePicker(
          context,
          initial: date,
          first: date.isBefore(today) ? date : today,
          last: date.isAfter(last) ? date : last,
          title: words.routinesDate,
        );
        if (chosen != null) onChanged(latest().copyWith(date: chosen));
      },
    );
  }
}

/// The days of a month, and which months.
List<Widget> monthRows(
  BuildContext context, {
  required ScheduleDraft Function() latest,
  required ValueChanged<ScheduleDraft> onChanged,
}) {
  final words = context.words;
  final draft = latest();
  final days = draft.monthDays.toList()..sort();
  final months = draft.months.toList()..sort();
  return [
    FcRow(
      title: words.routinesMonthDays,
      value: words.list([for (final day in days) words.number(day)]),
      subtitle: days.any((day) => day > 28) ? words.routinesShortMonths : null,
      onTap: () => chooseValues(
        context,
        title: words.routinesMonthDays,
        values: [for (var day = 1; day <= 31; day++) day],
        label: words.number,
        chosen: draft.monthDays,
        onChanged: (days) => onChanged(latest().copyWith(monthDays: days)),
      ),
    ),
    FcRow(
      title: words.routinesMonths,
      value: months.length == 12
          ? words.routinesEveryMonth
          : words.list([
              for (final month in months) words.monthName(month, short: true),
            ]),
      onTap: () => chooseValues(
        context,
        title: words.routinesMonths,
        values: ScheduleDraft.everyMonth,
        label: words.monthName,
        chosen: draft.months,
        onChanged: (months) => onChanged(latest().copyWith(months: months)),
      ),
    ),
  ];
}
