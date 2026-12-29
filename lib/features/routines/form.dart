import 'package:fc_client/fc_client.dart';
import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/widgets.dart' show StringCharacters;

import 'schedule/draft.dart';

/// What the editor holds: the fields of a routine before they are saved.
final class RoutineForm {
  const RoutineForm({
    required this.schedule,
    this.original,
    this.asOpened,
    this.machineId,
    this.agentId,
    this.prompt = '',
    this.name = '',
    this.model,
    this.deliverTo,
    this.may = const {},
    this.repeatLimit,
  });

  /// The form of [routine], to change it. [may] is what it may do without
  /// asking.
  factory RoutineForm.of(
    Routine routine,
    DateTime now, {
    Set<String> may = const {},
  }) {
    final schedule = ScheduleDraft.of(routine.timing, now);
    return RoutineForm(
      schedule: schedule,
      original: routine,
      asOpened: schedule,
      machineId: routine.machineId,
      agentId: routine.agentId,
      prompt: routine.prompt,
      name: routine.name,
      model: routine.model,
      deliverTo: routine.deliverTo,
      may: may,
      repeatLimit: routine.repeatLimit,
    );
  }

  /// Null when the schedule of the routine cannot be edited here.
  final ScheduleDraft? schedule;

  /// The routine that is changed. Null for a new one.
  final Routine? original;

  /// [schedule] as it was when the editor opened.
  final ScheduleDraft? asOpened;

  final String? machineId;
  final String? agentId;
  final String prompt;

  /// What the user typed. Empty to take [suggestedName].
  final String name;

  /// Null for the usual one.
  final String? model;

  /// Null for a chat of its own.
  final String? deliverTo;

  /// The tools it may use without asking. Only this phone knows such.
  final Set<String> may;

  /// After how many runs it ends. Null when it goes on.
  final int? repeatLimit;

  /// The first line of the instruction, as far as it fits a list.
  static String suggestedName(String prompt) {
    final line = prompt
        .split('\n')
        .map((line) => line.trim())
        .firstWhere((line) => line.isNotEmpty, orElse: () => '');
    final sentence = line.split(RegExp(r'(?<=[.!?])\s|[。！？]')).first;
    final text = sentence.replaceFirst(RegExp(r'[.!?。]+$'), '');
    const most = 40;
    if (text.characters.length <= most) return text;
    final cut = text.characters.take(most).toString();
    final space = cut.lastIndexOf(' ');
    return '${(space > most ~/ 2 ? cut.substring(0, space) : cut).trimRight()}…';
  }

  String get effectiveName =>
      name.trim().isEmpty ? suggestedName(prompt) : name.trim();

  /// What the machine is told about when. A schedule that was not touched stays
  /// exactly as it was written.
  RoutineTiming get timing => switch ((original, schedule)) {
    (final original?, final schedule) when schedule == asOpened =>
      original.timing,
    (_, final schedule?) => schedule.timing,
    (final original?, null) => original.timing,
    (null, null) => throw StateError('A new routine has a schedule'),
  };

  /// Whether the schedule has to be checked: not when it stays as it is.
  bool get isRescheduled => original == null || schedule != asOpened;

  RoutineDraft get draft => RoutineDraft(
    agentId: agentId!,
    name: effectiveName,
    prompt: prompt.trim(),
    timing: timing,
    model: model,
    deliverTo: deliverTo,
    isEnabled: _isEnabled,
    repeatLimit: canEnd ? repeatLimit : null,
  );

  /// A routine is on or paused as before. One that got a new time after its last
  /// run is meant to run then.
  bool get _isEnabled {
    final original = this.original;
    if (original == null || original.isEnabled) return true;
    return timing is RunByHand || isRescheduled && original.isDone;
  }

  /// Whether the routine runs again and again, so that it can have an end.
  bool get canEnd => switch (timing) {
    RunEvery() || RunByCron() || RunOnEvent() => true,
    RunOnce() || RunByHand() || RunOtherwise() => false,
  };

  /// Whether the user has typed or chosen something that [other] does not have.
  bool differsFrom(RoutineForm other) =>
      prompt.trim() != other.prompt.trim() ||
      name.trim() != other.name.trim() ||
      schedule != other.schedule ||
      agentId != other.agentId ||
      machineId != other.machineId ||
      model != other.model ||
      deliverTo != other.deliverTo ||
      repeatLimit != other.repeatLimit ||
      !setEquals(may, other.may);

  RoutineForm copyWith({
    ScheduleDraft? schedule,
    String? prompt,
    String? name,
    String? Function()? model,
    String? Function()? deliverTo,
    Set<String>? may,
    int? Function()? repeatLimit,
  }) => RoutineForm(
    schedule: schedule ?? this.schedule,
    original: original,
    asOpened: asOpened,
    machineId: machineId,
    agentId: agentId,
    prompt: prompt ?? this.prompt,
    name: name ?? this.name,
    model: model == null ? this.model : model(),
    deliverTo: deliverTo == null ? this.deliverTo : deliverTo(),
    may: may ?? this.may,
    repeatLimit: repeatLimit == null ? this.repeatLimit : repeatLimit(),
  );

  /// The same after [routine] was made from it. Saving again changes that one
  /// instead of making another.
  RoutineForm savedAs(Routine routine) => RoutineForm(
    schedule: schedule,
    original: routine,
    asOpened: schedule,
    machineId: machineId,
    agentId: agentId,
    prompt: prompt,
    name: name,
    model: model,
    deliverTo: deliverTo,
    may: may,
    repeatLimit: repeatLimit,
  );

  /// For another agent. A model and a place to send to belong to its machine,
  /// and a permission to the agent.
  RoutineForm of(String machineId, String agentId) {
    final isSameMachine = machineId == this.machineId;
    // Other machines know nothing but times.
    final waits = schedule?.kind == RepeatKind.event && !isSameMachine;
    return RoutineForm(
      schedule: waits ? schedule!.copyWith(kind: RepeatKind.daily) : schedule,
      original: original,
      asOpened: asOpened,
      machineId: machineId,
      agentId: agentId,
      prompt: prompt,
      name: name,
      model: isSameMachine ? model : null,
      deliverTo: isSameMachine ? deliverTo : null,
      may: isSameMachine && agentId == this.agentId ? may : const {},
      repeatLimit: repeatLimit,
    );
  }
}
