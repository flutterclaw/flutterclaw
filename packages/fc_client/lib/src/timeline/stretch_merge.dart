import '../api/timeline.dart';
import 'same_item.dart';
import 'step_changes.dart';
import 'stretch.dart';

/// Gives [stored], which was read from the rows of the machine, what only the
/// one that was on the screen knows, and its objects where nothing changed.
///
/// The machine does not store: how long a tool ran and what it reported in one
/// line, what helpers did, what was asked and answered, its remarks, and the
/// time at which this phone saw something begin.
void mergeStretch(Stretch stored, Stretch shown) {
  stored
    ..takeItemsOf(shown)
    ..head = stored.isResumed ? null : _head(stored.head, shown.head)
    ..at = shown.at ?? stored.at
    ..duration = shown.duration ?? stored.duration
    ..failure = _failure(stored.failure, shown.failure)
    ..todos = shown.todos
    ..isOver = shown.isOver;
  mergePart(stored, shown);
}

/// The same for [shown] that turned out to be a part of [stored], such as the
/// end of a turn whose beginning was not known.
void mergePart(Stretch stored, Stretch shown) {
  if (stored.asks.isEmpty) stored.asks.addAll(shown.asks);
  if (stored.notices.isEmpty) stored.notices.addAll(shown.notices);
  if (stored.laterNotices.isEmpty) {
    stored.laterNotices.addAll(shown.laterNotices);
  }
  stored.latestTodos ??= shown.latestTodos;

  final steps = {for (final step in shown.steps) step.id: step};
  for (final step in stored.steps) {
    final known = steps[step.id];
    if (known != null) _mergeStep(stored, step, known);
  }
  stored.touch();
}

/// Completes [shown], which was watched, with what [stored] has from before.
/// What was seen of the rest is more than the rows had.
void completeStretch(Stretch shown, Stretch stored) {
  mergeStretch(stored, shown);
  final names = {
    for (final from in [stored, shown])
      for (final MapEntry(key: call, value: (step, index))
          in from.calls.entries)
        call: step.uses[index].id,
  };
  final known = {for (final step in shown.steps) step.id};
  // Without any step it has just begun, and the events of them all will come.
  final before = known.isEmpty
      ? const <Step>[]
      : stored.steps.takeWhile((step) => !known.contains(step.id)).toList();
  // A page can begin between the calls of one step and their results.
  final moved = {
    for (final step in before) ...{for (final use in step.uses) use.id},
  };
  if (moved.isNotEmpty) {
    for (final step in shown.steps) {
      step.uses.removeWhere((use) => moved.contains(use.id));
    }
    shown.steps.removeWhere((step) => step.isEmpty);
  }
  shown.steps.insertAll(0, before);
  final places = {
    for (final step in shown.steps)
      for (final (index, use) in step.uses.indexed)
        // One that is still being written has no call yet.
        if (use is! ToolStep || use.state != StepState.preparing)
          use.id: (step, index),
  };
  shown
    ..names.learn(stored.names)
    ..calls.clear()
    ..calls.addAll({
      for (final MapEntry(key: call, value: id) in names.entries)
        call: ?places[id],
    })
    ..head = stored.head
    ..rows.clear()
    ..rows.addAll(stored.rows)
    ..rowSteps.addAll(stored.rowSteps)
    ..turnId = stored.turnId ?? shown.turnId
    ..isCutOff = stored.isCutOff
    ..touch();
  shown.strays.addAll(stored.strays.where(shown.calls.containsKey));
}

TimelineItem? _head(TimelineItem? stored, TimelineItem? shown) {
  if (stored is! UserMessage || shown is! UserMessage) return stored ?? shown;
  if (stored.id != shown.id) return stored;
  final hasOwnFiles =
      shown.files.isNotEmpty && shown.files.length == stored.files.length;
  return keepItem(
    shown,
    UserMessage(
      id: shown.id,
      at: shown.at ?? stored.at,
      // The words as they were typed, unless the machine has others.
      text: _isSameText(stored.text, shown.text) ? shown.text : stored.text,
      files: hasOwnFiles ? shown.files : stored.files,
      send: shown.send,
      author: stored.author ?? shown.author,
      origin: stored.origin ?? shown.origin,
      wasSteering: stored.wasSteering,
      canEdit: stored.canEdit,
      rowId: stored.rowId ?? shown.rowId,
    ),
  );
}

bool _isSameText(String a, String b) => a.trim() == b.trim();

ChatFailure? _failure(ChatFailure? stored, ChatFailure? shown) {
  if (stored == null || shown == null) return stored ?? shown;
  return ChatFailure(
    id: shown.id,
    at: shown.at ?? stored.at,
    kind: stored.kind == FailureKind.other ? shown.kind : stored.kind,
    detail: stored.detail ?? shown.detail,
    provider: stored.provider ?? shown.provider,
    model: stored.model ?? shown.model,
    retryAt: stored.retryAt ?? shown.retryAt,
    canContinue: stored.canContinue || shown.canContinue,
    canRetry: stored.canRetry && shown.canRetry,
  );
}

void _mergeStep(Stretch into, Step stored, Step shown) {
  if (stored.thought case final thought?) {
    stored.thought = Thought(
      id: thought.id,
      text: thought.text,
      duration: thought.duration ?? shown.thought?.duration,
    );
  }
  if (stored.text case final text?) {
    stored.text = StepText(
      text: text.text,
      files: text.files,
      at: shown.text?.at ?? text.at,
      rowId: text.rowId,
      model: text.model ?? shown.text?.model,
      standsInFor: text.standsInFor ?? shown.text?.standsInFor,
      effort: text.effort ?? shown.text?.effort,
      footer: text.footer ?? shown.text?.footer,
      // It can also be taken back.
      delivery: text.delivery,
      pictures: text.pictures,
      // Rows do not say when a limit cut it off.
      end: switch ((text.end, shown.text?.end)) {
        (ReplyEnd.complete, ReplyEnd.cut) => ReplyEnd.cut,
        (final end, _) => end,
      },
    );
  }
  final known = {for (final use in shown.uses) use.id: use};
  for (final (index, use) in stored.uses.indexed) {
    switch ((use, known.remove(use.id))) {
      case (final ToolStep use, final ToolStep other):
        stored.uses[index] = _tool(use, other);
      case (final Helper use, final Helper other):
        stored.uses[index] = Helper(
          id: use.id,
          goal: use.goal.isEmpty ? other.goal : use.goal,
          state: use.state,
          summary: use.summary ?? other.summary,
          stepCount: other.stepCount ?? use.stepCount,
          duration: other.duration ?? use.duration,
          chatId: other.chatId ?? use.chatId,
        );
      default:
    }
  }
  // Helpers whose results the machine did not store.
  for (final helper in known.values.whereType<Helper>()) {
    final owner = helper.id.substring(0, helper.id.lastIndexOf(':'));
    var place = stored.uses.indexWhere((use) => use.id == owner) + 1;
    if (place == 0) continue;
    while (place < stored.uses.length && stored.uses[place] is Helper) {
      place++;
    }
    stored.uses.insert(place, helper);
    into.calls.updateAll(
      (_, use) => identical(use.$1, stored) && use.$2 >= place
          ? (stored, use.$2 + 1)
          : use,
    );
  }
}

ToolStep _tool(ToolStep stored, ToolStep shown) {
  final hadResult = shown.isEndKnown;
  final hasMore =
      hadResult &&
      stored.isOutputCut &&
      (shown.output?.length ?? 0) > (stored.output?.length ?? 0);
  return ToolStep(
    id: stored.id,
    tool: stored.tool,
    arguments: stored.arguments.isEmpty ? shown.arguments : stored.arguments,
    target: stored.target ?? shown.target,
    label: stored.label ?? shown.label,
    // Events say whether it failed; rows only let that be guessed.
    state: hadResult ? shown.state : stored.state,
    startedAt: shown.startedAt ?? stored.startedAt,
    duration: shown.duration ?? stored.duration,
    summary: shown.summary ?? stored.summary,
    output: hasMore ? shown.output : stored.output ?? shown.output,
    isOutputCut: hasMore ? shown.isOutputCut : stored.isOutputCut,
    diff: stored.diff ?? shown.diff,
    files: stored.files.isEmpty ? shown.files : stored.files,
    place: stored.place ?? shown.place,
    isParallel: stored.isParallel,
  );
}
