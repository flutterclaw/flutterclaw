import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/look/machines.dart';
import '../../words/words.dart';
import 'clock_place.dart';
import 'schedule/next_runs.dart';
import 'schedule_words.dart';
import 'upcoming.dart';

/// The next three runs, with what the clocks do to them.
class UpcomingSection extends StatelessWidget {
  const UpcomingSection({
    required this.routine,
    required this.place,
    required this.now,
    super.key,
  });

  final Routine routine;
  final ClockPlace place;
  final DateTime Function() now;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final isOver = !routine.isEnabled || routine.isDone;
    if (isOver || routine.timing is RunByHand || routine.timing is RunOnEvent) {
      return const SizedBox.shrink();
    }
    final upcoming = Upcoming.of(routine, now(), place.zone);
    final notes = [
      if (upcoming.isByMachineClock)
        words.routinesZoneUnknown(place.machine.nameWithin(context))
      else if (place.timeZone != null)
        ?place.note(context, now()),
      ?place.latenessNote(words),
    ];
    final footer = notes.isEmpty ? null : notes.join('\n');
    if (upcoming.runs.isEmpty) {
      return footer == null
          ? const SizedBox.shrink()
          : FcSection(
              footer: footer,
              children: [
                FcRow(icon: FcIcon.calendar, title: words.routinesCustom),
              ],
            );
    }
    return FcSection(
      header: words.routinesNextRuns,
      footer: footer,
      children: [
        for (final run in upcoming.runs) UpcomingRow(run, place: place),
      ],
    );
  }
}

/// One time a routine will run.
class UpcomingRow extends StatelessWidget {
  const UpcomingRow(this.run, {required this.place, super.key});

  final NextRun run;
  final ClockPlace place;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final when = When.of(context);
    final written = switch (run.written) {
      final wall? => words.clock(when, wall.hour, wall.minute),
      null => '',
    };
    return FcRow(
      icon: FcIcon.calendar,
      title: when.full(run.at),
      subtitle: switch (run.note) {
        ClockNote.skippedHour => words.routinesClockSkipped(written),
        ClockNote.repeatedHour => words.routinesClockRepeated(written),
        null => place.there(words, when, run.at),
      },
    );
  }
}
