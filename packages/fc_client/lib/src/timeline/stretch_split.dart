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

/// Puts the steps of [parts], what was watched of a turn, where the rows have
/// them: a note was read earlier or later than it seemed. The rows can lack the
/// end of the turn, so what follows a step goes with it.
void placeSteps(List<Stretch> parts, List<Stretch> stored) {
  final places = {
    for (final stretch in stored)
      for (final step in stretch.steps) step.id: stretch.key,
  };
  final byKey = {for (final part in parts) part.key: part};
  final early = <_Move>[];
  final late = <_Move>[];
  for (final (index, part) in parts.indexed) {
    if (!part.isWatched) continue;
    var place = part;
    final moved = <Stretch, List<Step>>{};
    for (final step in part.steps) {
      place = byKey[places[step.id]] ?? place;
      if (place != part) moved.putIfAbsent(place, () => []).add(step);
    }
    for (final MapEntry(key: other, value: steps) in moved.entries) {
      final isLate = parts.indexOf(other) > index;
      (isLate ? late : early).add((from: part, to: other, steps: steps));
    }
  }
  void move(_Move move, {required bool atEnd}) {
    final (:from, :to, :steps) = move;
    _moveSteps(steps, from: from, to: to, atEnd: atEnd);
    from.touch();
    to
      ..changedAt ??= from.changedAt
      ..touch();
  }

  for (final early in early) {
    move(early, atEnd: true);
  }
  for (final late in late.reversed) {
    move(late, atEnd: false);
  }
}

typedef _Move = ({Stretch from, Stretch to, List<Step> steps});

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
