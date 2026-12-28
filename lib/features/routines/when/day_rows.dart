import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';
import '../schedule/draft.dart';
import '../schedule_words.dart';
import 'round_button.dart';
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
      onTap: () => chooseSeveral(
        context,
        title: words.routinesMonthDays,
        chosen: draft.monthDays,
        builder: _monthGrid,
        onChanged: (days) => onChanged(latest().copyWith(monthDays: days)),
      ),
    ),
    FcRow(
      title: words.routinesMonths,
      value: months.length == 12
          ? words.routinesEveryMonth
          : words.begin(
              words.list([
                for (final month in months) words.monthName(month, short: true),
              ]),
            ),
      onTap: () => chooseSeveral(
        context,
        title: words.routinesMonths,
        chosen: draft.months,
        builder: _monthList,
        onChanged: (months) => onChanged(latest().copyWith(months: months)),
      ),
    ),
  ];
}

/// The 31 days a month can have, seven in a row. They keep their places while
/// the user taps through them.
Widget _monthGrid(
  BuildContext context,
  Set<int> chosen,
  ValueChanged<int> onTap,
) {
  final words = context.words;
  return Column(
    children: [
      for (var first = 1; first <= 31; first += 7)
        Row(
          children: [
            for (var day = first; day < first + 7; day++)
              Expanded(
                child: day > 31
                    ? const SizedBox.shrink()
                    : RoundButton(
                        label: words.number(day),
                        name: words.number(day),
                        isChosen: chosen.contains(day),
                        onTap: () => onTap(day),
                      ),
              ),
          ],
        ),
    ],
  );
}

Widget _monthList(
  BuildContext context,
  Set<int> chosen,
  ValueChanged<int> onTap,
) => FcSection(
  margin: EdgeInsets.zero,
  children: [
    for (final month in ScheduleDraft.everyMonth)
      FcCheckRow.multiple(
        title: context.words.begin(context.words.monthName(month)),
        selected: chosen.contains(month),
        onTap: () => onTap(month),
      ),
  ],
);
