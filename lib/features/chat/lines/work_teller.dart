import 'dart:convert';

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';

import '../../../app/look/deeds.dart';
import '../../../words/words.dart';
import 'live_texts.dart';

/// Tells what an agent does and has done in the words of people.
///
/// Remembers the steps it has told already, because a turn with a hundred of them
/// changes with every single one.
final class WorkTeller {
  WorkTeller(
    this.words, {
    required this.when,
    required this.texts,
    required this.showsThoughts,
    this.onHelper,
    this.onCutOutput,
  });

  final Words words;
  final When when;
  final LiveTexts texts;

  /// Whether the user wants to read what a model thinks.
  final bool showsThoughts;

  /// Opens the chat of a helper.
  final void Function(String chatId)? onHelper;

  /// Somebody opens a step that shows only the beginning of its output.
  final void Function(String stepId)? onCutOutput;

  final Expando<FcWorkEntry> _told = Expando();

  /// Most waits take seconds. Then the time it is now would say nothing.
  String? _laterOf(WorkPause pause) =>
      pause.until == null ? null : when.later(pause.until!);

  /// The one line about what happens right now, and since when.
  ({String label, DateTime? since}) now(Work work) {
    if (work.waitsFor case final pause?) {
      return (
        label: switch (pause.reason) {
          WorkPauseReason.user => soFar(work),
          WorkPauseReason.compaction => words.chatWaitsCompaction,
          WorkPauseReason.network => words.chatWaitsNetwork,
          WorkPauseReason.phone => words.chatWaitsPhone,
          WorkPauseReason.provider => switch (_laterOf(pause)) {
            final time? => words.chatWaitsProviderUntil(time),
            null => words.chatWaitsProvider,
          },
          WorkPauseReason.limit => switch (_laterOf(pause)) {
            final time? => words.chatWaitsLimitUntil(time),
            null => words.chatWaitsLimit,
          },
        },
        since: null,
      );
    }
    final running = [
      for (final entry in work.entries)
        if (entry is ToolStep && _isRunning(entry.state)) entry,
    ];
    if (running.isNotEmpty) {
      final first = running.first;
      final what = _labelOf(first);
      return (
        label: running.length == 1
            ? what
            : words.chatDoingMore(running.length - 1, what),
        since: first.startedAt,
      );
    }
    final helpers = [
      for (final entry in work.entries)
        if (entry is Helper && _isRunning(entry.state)) entry,
    ];
    if (helpers.isNotEmpty) {
      return (
        label: words.doing(DeedOfTool('delegate_task', const {})),
        since: null,
      );
    }
    return (
      label: words.chatThinking,
      since: work.entries.length < 2 ? work.at : null,
    );
  }

  /// Where the step runs that is under way, if that is somewhere else.
  String? placeOf(Work work) {
    for (final entry in work.entries.reversed) {
      if (entry is ToolStep && _isRunning(entry.state)) return entry.place;
    }
    return null;
  }

  /// "3 steps so far", while the user is asked.
  String soFar(Work work) => switch (_stepsOf(work)) {
    0 => words.chatWaitsForYou,
    final steps => words.chatSoFar(steps),
  };

  static int _stepsOf(Work work) => work.entries
      .where((entry) => entry is ToolStep || entry is Helper)
      .length;

  static bool _isRunning(StepState state) =>
      state == StepState.running || state == StepState.preparing;

  /// The line over work that is over. Null for "Worked for 18 s · 3 steps",
  /// which the component says by itself.
  String? titleOf(Work work) {
    final steps = _stepsOf(work);
    final duration = work.duration;
    if (steps == 0 && work.entries.every((entry) => entry is Thought)) {
      return duration == null || duration < const Duration(seconds: 1)
          ? words.chatThoughts
          : words.chatThoughtFor(words.duration(duration));
    }
    if (duration != null && duration >= const Duration(seconds: 1)) return null;
    return steps == 0 ? words.chatDetails : words.chatWorked(steps);
  }

  /// Whether the last word on something was that it failed. A step that failed and
  /// was tried again with success is nobody's business.
  static bool failedForGood(Work work) => switch (work.entries.lastOrNull) {
    ToolStep(:final state) || Helper(:final state) => state == StepState.failed,
    _ => false,
  };

  List<FcWorkEntry> entriesOf(Work work) => [
    for (final entry in work.entries)
      if (entry is! Thought || _isShown(entry))
        _told[entry] ??= switch (entry) {
          ToolStep() => _step(entry),
          Helper() => _helper(entry),
          Interim(:final id, :final text) => FcInterimText(id: id, text: text),
          Thought(:final id, live: final live?) => FcThinking.live(
            id: id,
            stream: texts.of(live),
          ),
          Thought(:final id, :final text, :final duration) => FcThinking(
            id: id,
            text: text,
            duration: duration,
          ),
        },
  ];

  /// Whether there is anything to unfold.
  bool hasEntries(Work work) =>
      work.entries.any((entry) => entry is! Thought || _isShown(entry));

  bool _isShown(Thought thought) =>
      showsThoughts && (thought.live != null || thought.text.trim().isNotEmpty);

  String _labelOf(ToolStep step) {
    final deed = DeedOfTool(step.tool, step.arguments);
    if (deed.deed == null) {
      if (step.label case final label? when label.trim().isNotEmpty) {
        return label;
      }
    }
    // "Sent a message · Not run" would contradict itself.
    return step.state == StepState.done ? words.did(deed) : words.doing(deed);
  }

  FcStep _step(ToolStep step) {
    final deed = DeedOfTool(step.tool, step.arguments, target: step.target);
    final isRunning = _isRunning(step.state);
    return FcStep(
      id: step.id,
      label: _labelOf(step),
      target: deed.target,
      icon: deed.icon,
      state: switch (step.state) {
        StepState.preparing || StepState.running => FcStepState.running,
        StepState.done => FcStepState.done,
        StepState.failed => FcStepState.failed,
        StepState.skipped => FcStepState.skipped,
      },
      duration: isRunning ? null : step.duration,
      startedAt: isRunning ? step.startedAt : null,
      place: step.place,
      result: isRunning
          ? step.message ??
                switch (step.progress) {
                  final share? => words.chatPercent(words.percent(share)),
                  null => null,
                }
          : step.summary,
      details: _details(step, deed),
      parallel: step.isParallel,
      onUnfold: step.isOutputCut ? () => onCutOutput?.call(step.id) : null,
    );
  }

  List<FcDetail> _details(ToolStep step, DeedOfTool deed) {
    final command = step.arguments['command'];
    final diff = step.diff;
    final output = step.output;
    return [
      if (deed.deed == Deed.runCommand && command is String)
        FcDetail.code(words.chatCommand, command, language: 'bash')
      // The change says more than what it was made from.
      else if (step.arguments.isNotEmpty && diff == null)
        FcDetail.json(words.chatInput, _json(step.arguments)),
      if (diff != null) FcDetail.diff(deed.target ?? words.chatDetails, diff),
      if (output != null && output.trim().isNotEmpty)
        FcDetail.output(
          step.isOutputCut ? words.chatOutputCut : words.chatOutput,
          output,
        ),
    ];
  }

  static String _json(Map<String, Object?> arguments) {
    try {
      return const JsonEncoder.withIndent('  ').convert(arguments);
    } on JsonUnsupportedObjectError {
      return '$arguments';
    }
  }

  FcStep _helper(Helper helper) {
    final isRunning = _isRunning(helper.state);
    final chatId = helper.chatId;
    final onHelper = this.onHelper;
    return FcStep(
      id: helper.id,
      label: helper.goal,
      target: switch (helper.stepCount) {
        final count? when count > 0 => words.chatHelperSteps(count),
        _ => null,
      },
      icon: FcIcon.helper,
      state: switch (helper.state) {
        StepState.preparing || StepState.running => FcStepState.running,
        StepState.done => FcStepState.done,
        StepState.failed => FcStepState.failed,
        StepState.skipped => FcStepState.skipped,
      },
      duration: isRunning ? null : helper.duration,
      result: isRunning ? helper.activity : helper.summary,
      onOpen: chatId == null || onHelper == null
          ? null
          : () => onHelper(chatId),
    );
  }
}
