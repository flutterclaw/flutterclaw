import '../api/timeline.dart';
import 'step_names.dart';
import 'stretch.dart';

/// Moves everything in [stretch] after what [stored] has into [next], because
/// the user said something in between, or because that is another turn.
void splitStretch(Stretch stretch, Stretch next, {required Stretch stored}) {
  final own = {for (final step in stored.steps) step.id};
  final at = stretch.steps.lastIndexWhere((step) => own.contains(step.id)) + 1;
  _moveSteps(stretch.steps.sublist(at), from: stretch, to: next);
  next
    ..names = stretch.names
    ..drafts.addAll(stretch.drafts)
    ..isAtBoundary = stretch.isAtBoundary
    ..asks.addAll(stretch.asks.where((item) => item.state is AskOpen))
    ..pause = stretch.pause
    ..isRunning = stretch.isRunning
    ..changedAt = stretch.changedAt
    ..goesOn = stretch.goesOn
    ..isOver = stretch.isOver;
  stretch
    ..names = StepNames.after(stored.names)
    ..asks.removeWhere((item) => item.state is AskOpen);
  if (stored.failure == null) {
    next.failure = stretch.failure;
    stretch.failure = null;
  }
  stretch
    ..drafts.clear()
    ..pause = null
    ..isRunning = false
    ..isOver = false
    ..goesOn = stored.goesOn
    ..touch();
}

/// Puts the steps of [stretch] and of [note], which goes on with the turn, where
/// the rows have them: [before] and [behind] the note. It was read earlier or
/// later than it seemed.
void placeNote(
  Stretch stretch,
  Stretch note, {
  required Stretch before,
  required Stretch behind,
}) {
  final late = _stepsOf(behind, stretch);
  final early = _stepsOf(before, note);
  if (late.isEmpty && early.isEmpty) return;
  _moveSteps(late, from: stretch, to: note);
  _moveSteps(early, from: note, to: stretch, atEnd: true);
  stretch.touch();
  note.touch();
}

/// Those in [shown] that [stored] has.
List<Step> _stepsOf(Stretch stored, Stretch shown) {
  final ids = {for (final step in stored.steps) step.id};
  return [
    for (final step in shown.steps)
      if (ids.contains(step.id)) step,
  ];
}

void _moveSteps(
  List<Step> steps, {
  required Stretch from,
  required Stretch to,
  bool atEnd = false,
}) {
  final moved = {
    for (final MapEntry(:key, :value) in from.calls.entries)
      if (steps.contains(value.$1)) key: value,
  };
  // When a model uses an id again, the last one counts.
  to.calls.addAll({
    for (final MapEntry(:key, :value) in moved.entries)
      if (atEnd || !to.calls.containsKey(key)) key: value,
  });
  moved.keys.forEach(from.calls.remove);
  from.steps.removeWhere(steps.contains);
  to.steps.insertAll(atEnd ? to.steps.length : 0, steps);
}
