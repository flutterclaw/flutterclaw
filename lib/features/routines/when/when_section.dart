import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:fc_runtime/fc_runtime.dart'
    show CronExpression, CronFormatException;
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';
import '../clock_place.dart';
import '../schedule/draft.dart';
import '../schedule/next_runs.dart';
import '../schedule/zones.dart';
import '../schedule_words.dart';
import '../upcoming.dart';
import '../upcoming_section.dart';
import 'day_buttons.dart';
import 'day_rows.dart';
import 'interval_rows.dart';
import 'time_rows.dart';
import 'trigger_fields.dart';

/// The part of the form that says when: how it repeats, then only what that way
/// needs, and when it will run.
class ScheduleSection extends StatefulWidget {
  const ScheduleSection({
    required this.draft,
    required this.onChanged,
    required this.now,
    required this.place,
    required this.original,
    required this.showsProblem,
    this.others = const [],
    this.beginsWithPage = false,
    super.key,
  });

  final ScheduleDraft draft;
  final ValueChanged<ScheduleDraft> onChanged;
  final DateTime now;

  /// Whose clock reads the schedule.
  final ClockPlace place;

  /// The routine as it is now, or null for a new one.
  final Routine? original;

  /// The user has tried to save.
  final bool showsProblem;

  /// The routines this one can run after.
  final List<Routine> others;

  /// Whether the address of the page to watch is what the user has to write
  /// first.
  final bool beginsWithPage;

  @override
  State<ScheduleSection> createState() => _ScheduleSectionState();
}

class _ScheduleSectionState extends State<ScheduleSection> {
  late final _count = TextEditingController(
    text: widget.draft.count > 0 ? '${widget.draft.count}' : '',
  );
  late final _expression = TextEditingController(text: widget.draft.expression);

  ScheduleDraft get _draft => widget.draft;

  @override
  void dispose() {
    _count.dispose();
    _expression.dispose();
    super.dispose();
  }

  String _kind(Words words, RepeatKind kind) => switch (kind) {
    RepeatKind.once => words.routinesKindOnce,
    RepeatKind.daily => words.routinesKindDaily,
    RepeatKind.days => words.routinesKindDays,
    RepeatKind.monthly => words.routinesKindMonthly,
    RepeatKind.yearly => words.routinesKindYearly,
    RepeatKind.interval => words.routinesKindInterval,
    RepeatKind.event => words.routinesKindEvent,
    RepeatKind.byHand => words.routinesKindByHand,
    RepeatKind.cron => words.routinesKindCron,
  };

  /// Another way to repeat. An expression begins with what was chosen before.
  void _choose(RepeatKind kind) {
    var next = _draft.copyWith(kind: kind);
    if (kind == RepeatKind.cron && _draft.expression.isEmpty) {
      final written = switch (_draft.timing) {
        RunByCron(:final expression) when _draft.kind != RepeatKind.byHand =>
          expression,
        _ => '0 9 * * *',
      };
      _expression.text = written;
      next = next.copyWith(expression: written);
    }
    widget.onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final when = When.of(context);
    final problem = _draft.problem(widget.now);
    final error = problem == null ? null : _said(words, when, problem);
    final isCron = _draft.kind == RepeatKind.cron;
    final isEvent = _draft.kind == RepeatKind.event;
    final runs = problem != null ? const <NextRun>[] : _runs();
    final notes = [
      if (isCron) words.routinesExpressionHelp,
      if (_draft.kind == RepeatKind.byHand) words.routinesByHandMore,
      if (!isCron && runs.isNotEmpty) ...[
        words.routinesNext(when.within.full(runs.first.at)),
        ?widget.place.there(words, when, runs.first.at),
      ],
      if (_draft.usesClock) ?widget.place.note(context, widget.now),
      if (_draft.kind != RepeatKind.byHand && !isEvent)
        ?widget.place.latenessNote(words, advice: true),
    ];
    // A problem of the text fields stands at the field itself.
    final belowSection = switch (problem) {
      ScheduleProblem.interval ||
      ScheduleProblem.cron ||
      ScheduleProblem.trigger ||
      null => false,
      ScheduleProblem.never => !isCron,
      ScheduleProblem.past => widget.showsProblem,
      _ => true,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FcSection(
          header: words.routinesWhen,
          footer: belowSection || notes.isEmpty ? null : notes.join('\n'),
          children: [_repeat(context), ..._rows(context, problem, error)],
        ),
        if (belowSection) _Problem(error!),
        if (isEvent)
          TriggerFields(
            draft: _draft.trigger,
            showsProblem: widget.showsProblem,
            others: widget.others,
            beginsWithPage: widget.beginsWithPage,
            onChanged: (trigger) =>
                widget.onChanged(_draft.copyWith(trigger: trigger)),
          ),
        if (isCron && runs.isNotEmpty)
          FcSection(
            header: words.routinesNextRuns,
            children: [
              for (final run in runs) UpcomingRow(run, place: widget.place),
            ],
          ),
      ],
    );
  }

  /// Empty when it is not known: a machine may have another clock.
  List<NextRun> _runs() {
    final timing = _draft.timing;
    if (_draft.kind == RepeatKind.byHand) return const [];
    if ((timing, widget.original) case (
      final RunEvery timing,
      final original?,
    )) {
      final was = original.timing;
      return was is RunEvery && was.interval == timing.interval
          ? Upcoming.of(original, widget.now, null).runs
          : runsOfNewInterval(
              original,
              timing,
              widget.place.machine.kind,
              widget.now,
            );
    }
    final zone = _draft.usesClock ? widget.place.zone : RoutineZone.phone;
    return zone == null ? const [] : nextRuns(timing, widget.now, zone);
  }

  Widget _repeat(BuildContext context) {
    final words = context.words;
    return FcMenu(
      actions: [
        for (final kind in RepeatKind.values)
          // Other machines know nothing but times.
          if (kind != RepeatKind.event ||
              kind == _draft.kind ||
              widget.place.machine.kind == MachineKind.phone)
            FcAction(
              label: _kind(words, kind),
              selected: kind == _draft.kind,
              section: switch (kind) {
                RepeatKind.event || RepeatKind.byHand => 1,
                RepeatKind.cron => 2,
                _ => 0,
              },
              onSelected: () => _choose(kind),
            ),
      ],
      builder: (context, open) => FcRow(
        title: words.routinesRepeat,
        value: _kind(words, _draft.kind),
        trailing: const FcRowArrow.choice(),
        disclosure: false,
        onTap: open,
      ),
    );
  }

  List<Widget> _rows(
    BuildContext context,
    ScheduleProblem? problem,
    String? error,
  ) {
    final words = context.words;
    // Every row starts from the draft as it is when it is answered: a picker
    // may stay open while something else changes.
    ScheduleDraft latest() => _draft;
    void change(ScheduleDraft draft) {
      if (mounted) widget.onChanged(draft);
    }

    final times = timeRows(context, latest: latest, onChanged: change);
    return switch (_draft.kind) {
      RepeatKind.once => [
        DateRow(latest: latest, onChanged: change, now: widget.now),
        ...times,
      ],
      RepeatKind.yearly => [
        DateRow(latest: latest, onChanged: change, now: widget.now),
        ...times,
      ],
      RepeatKind.daily => times,
      RepeatKind.days => [
        DayButtons(
          label: words.routinesDays,
          chosen: _draft.weekdays,
          onChanged: (days) => change(_draft.copyWith(weekdays: days)),
        ),
        ...times,
      ],
      RepeatKind.monthly => [
        ...monthRows(context, latest: latest, onChanged: change),
        ...times,
      ],
      RepeatKind.interval => [
        ...intervalRows(
          context,
          latest: latest,
          onChanged: change,
          count: _count,
          error: problem == ScheduleProblem.interval ? error : null,
        ),
      ],
      RepeatKind.event || RepeatKind.byHand => const [],
      RepeatKind.cron => [
        FcFieldRow(
          label: words.routinesExpression,
          controller: _expression,
          hint: '0 9 * * 1-5',
          autocorrect: false,
          error: widget.showsProblem || _expression.text.isNotEmpty
              ? error
              : null,
          onChanged: (value) => change(_draft.copyWith(expression: value)),
        ),
        // Said in words right where it is typed.
        if (problem == null)
          FcRow(
            icon: FcIcon.routines,
            title: words.cronSchedule(_draft.expression, When.of(context)),
          ),
      ],
    };
  }

  String _said(Words words, When when, ScheduleProblem problem) {
    switch (problem) {
      case ScheduleProblem.past:
        return words.routinesProblemPast;
      case ScheduleProblem.noDays:
        return words.routinesProblemNoDays;
      case ScheduleProblem.noMonths:
        return words.routinesProblemNoMonths;
      case ScheduleProblem.interval:
        return words.routinesProblemInterval;
      case ScheduleProblem.times:
        final first = _draft.times.first;
        final other = _draft.times.firstWhere(
          (time) => time.minute != first.minute,
        );
        return words.routinesProblemTimes(
          words.clock(when, first.hour, first.minute),
          words.clock(when, (first.hour + 12) % 24, first.minute),
          words.clock(when, other.hour, other.minute),
        );
      case ScheduleProblem.uneven:
        return _draft.unit == IntervalUnit.minutes
            ? words.routinesProblemUnevenMinutes
            : words.routinesProblemUnevenHours;
      case ScheduleProblem.hours:
        return words.routinesProblemHours;
      case ScheduleProblem.never:
        return words.routinesProblemNever;
      case ScheduleProblem.trigger:
        // Each field says it itself.
        return '';
      case ScheduleProblem.cron:
        try {
          CronExpression.parse(_draft.expression);
        } on CronFormatException catch (error) {
          if (error.field case final field?) {
            return words.routinesProblemField(field.name, '${error.source}');
          }
        }
        return words.routinesProblemParts;
    }
  }
}

/// What is wrong with a choice that has no field of its own.
class _Problem extends StatelessWidget {
  const _Problem(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsetsDirectional.fromSTEB(
      FcWidth.of(context).margin + FcSpace.x4,
      FcSpace.x2,
      FcWidth.of(context).margin,
      0,
    ),
    child: Semantics(
      liveRegion: true,
      child: WholeWords(
        text,
        style: context.type.footnote.copyWith(
          color: context.colors.tone(FcTone.danger).ink,
        ),
      ),
    ),
  );
}
