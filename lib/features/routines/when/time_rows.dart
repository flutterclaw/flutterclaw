import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';
import '../schedule/draft.dart';
import '../schedule_words.dart';

/// More times of a day would be an interval.
const int _mostTimes = 6;

/// The times of a day, each with a row, and one to add another.
List<Widget> timeRows(
  BuildContext context, {
  required ScheduleDraft Function() latest,
  required ValueChanged<ScheduleDraft> onChanged,
}) {
  final words = context.words;
  final when = When.of(context);
  final draft = latest();
  final isSingle = draft.kind == RepeatKind.once;
  final times = isSingle ? [draft.time] : draft.times;
  String said(FcTime time) => words.clock(when, time.hour, time.minute);

  Future<FcTime?> pick(FcTime initial) =>
      showFcTimePicker(context, initial: initial, title: words.routinesTime);
  Future<void> change(FcTime time) async {
    final chosen = await pick(time);
    if (chosen == null) return;
    final now = latest();
    onChanged(
      now.copyWith(
        times: isSingle
            ? [chosen]
            : [...now.times.where((t) => t != time), chosen],
      ),
    );
  }

  Future<void> add() async {
    // The same minutes in another hour, which one routine can always do.
    final last = times.last;
    final chosen = await pick(FcTime((last.hour + 1) % 24, last.minute));
    if (chosen == null) return;
    final now = latest();
    onChanged(now.copyWith(times: [...now.times, chosen]));
  }

  return [
    for (final time in times)
      FcRow(
        title: words.routinesTime,
        value: said(time),
        trailing: times.length < 2
            ? null
            : FcIconButton(
                icon: FcIcon.close,
                label: words.routinesRemoveTime(said(time)),
                size: FcButtonSize.small,
                quiet: true,
                onPressed: () {
                  final now = latest();
                  if (now.times.length < 2) return;
                  onChanged(
                    now.copyWith(times: [...now.times.where((t) => t != time)]),
                  );
                },
              ),
        onTap: () => change(time),
      ),
    if (!isSingle && times.length < _mostTimes)
      FcButtonRow(
        label: words.routinesAddTime,
        icon: FcIcon.add,
        onPressed: add,
      ),
  ];
}
