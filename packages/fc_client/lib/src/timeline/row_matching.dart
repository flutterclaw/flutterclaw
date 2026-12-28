import 'package:collection/collection.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../api/timeline.dart';
import 'key_book.dart';
import 'row_facts.dart';
import 'row_groups.dart';
import 'row_reader.dart';
import 'stretch.dart';
import 'tool_facts.dart';
import 'word_matching.dart';

/// Makes sure that rows lead to the ids that are on the screen already.
final class RowMatching {
  const RowMatching({
    required this._keys,
    required this._reader,
    required this._words,
  });

  final KeyBook _keys;
  final RowReader _reader;
  final WordMatching _words;

  /// Remembers ids of [stretch] that would not follow from its rows alone.
  void pin(Stretch stretch) {
    final first = stretch.rows.firstOrNull;
    // It can turn out to be more than one turn, of which the last one has it.
    if (stretch.replyStep?.text?.rowId case final reply?) {
      _keys.setReply(reply, stretch.turn);
    }
    if (first == null) return;
    if (!stretch.isNamed) return pinRows(stretch, stretch.rows);
    final row = first.rowId;
    if (row != null && stretch.key != _reader.idOf(first)) {
      _keys.setStretch(row, stretch.key);
    }
  }

  /// Remembers the ids that [rows] of [stretch] have, for when nothing before
  /// them is known.
  void pinRows(Stretch stretch, List<HermesMessage> rows) {
    final first = rows.firstOrNull?.rowId;
    if (first == null) return;
    _keys
      ..setStretch(first, stretch.key)
      ..setTurn(stretch.key, stretch.turn);
    for (final row in rows) {
      final step = stretch.rowSteps[row.rowId];
      if (step != null) _keys.setStep(row.rowId!, step);
    }
  }

  /// Whether [rows] have all of [stretch], from what it begins with.
  bool finds(Stretch stretch, List<HermesMessage> rows) {
    final head = stretch.head;
    var hasStart = false;
    for (final row in rows) {
      final key = _keyOf(row);
      if (key == stretch.key) return true;
      if (head is UserMessage && head.rowId == null && _words.says(row, head)) {
        return true;
      }
      // What comes before a note or a summary can belong to the same turn.
      hasStart = hasStart || key != null && row.part.canStartTurn;
      if (hasStart && _stepOf(stretch, row) != null) return true;
    }
    return false;
  }

  /// The key of the stretch that begins with [row]. Null when none does.
  String? _keyOf(HermesMessage row) => switch (row.part) {
    RowRole.agent ||
    RowRole.toolResult ||
    RowRole.failure ||
    RowRole.nothing => null,
    _ => _keys.stretchOf(row.rowId) ?? _reader.idOf(row),
  };

  /// Nobody typed what [running] does, and nothing names it. As the machine is
  /// still at it, it is what the rows end with.
  void linkLast(Stretch? running, List<HermesMessage> rows) {
    if (running == null || running.head != null || running.rows.isNotEmpty) {
      return;
    }
    if (finds(running, rows)) return;
    final start = rows.lastWhereOrNull(
      (row) => row.part != RowRole.steering && _keyOf(row) != null,
    );
    if (start == null || start.part != RowRole.hiddenPrompt) return;
    _keys.setStretch(start.rowId!, running.key);
  }

  /// Whether something begins in [rows]. A summary can stand in the middle of a
  /// turn.
  bool hasStart(List<HermesMessage> rows) =>
      rows.any((row) => row.part != RowRole.summary && _keyOf(row) != null);

  /// The keys of what the user said to a running turn in [rows].
  Iterable<String> notesIn(List<HermesMessage> rows) =>
      rows.where((row) => row.part == RowRole.steering).map(_keyOf).nonNulls;

  /// Finds the rows of what was only watched so far. [before] is what comes
  /// before [shown].
  void linkWatched(
    List<Stretch> shown,
    List<HermesMessage> rows, {
    Stretch? before,
  }) {
    var previous = before;
    var end = before?.lastRow;
    // The last row that is known to be over, also when nothing is known of what
    // came right before.
    var over = end;
    final groups = groupsOf(rows, isStart: false);
    for (final stretch in shown) {
      if (stretch.rows.isEmpty && !stretch.isNote) {
        _linkByTurn(stretch, groups, behind: over, shown: shown);
      }
      final last = _link(stretch, groups);
      if (last == null && stretch.head == null && stretch.rows.isEmpty) {
        _linkByPlace(previous, stretch, rows, end: end);
      }
      previous = stretch;
      end = last ?? stretch.lastRow;
      over = end ?? over;
    }
  }

  /// Leads the first of [groups] that has the turn of [stretch] to that, from
  /// the row [behind] on. When that is not known, it is the last one: the machine
  /// can have worked on the turn before others had their say.
  void _linkByTurn(
    Stretch stretch,
    List<RowGroup> groups, {
    required int? behind,
    required List<Stretch> shown,
  }) {
    final turn = stretch.turnId;
    // The name of the turn alone does not tell which part of it this is.
    bool isNamed(HermesMessage first) =>
        _keyOf(first) == stretch.key &&
        (!first.part.isOfNobody || _keys.stretchOf(first.rowId) != null);
    if (turn == null || groups.any((group) => isNamed(group.rows.first))) {
      return;
    }
    final starts = [
      for (final (index, (:rows, isCutOff: _)) in groups.indexed)
        if (rows.first case final first
            when first.turnId == turn &&
                first.part != RowRole.steering &&
                (first.rowId ?? 0) > (behind ?? 0) &&
                (index == 0 || groups[index - 1].rows.last.turnId != turn))
          first,
    ];
    final own = behind == null ? starts.lastOrNull : starts.firstOrNull;
    if (own == null) return;
    // The name it had can be that of something that is not shown any more.
    final name = _keys.stretchOf(own.rowId);
    if (shown.any((other) => other.key == name)) return;
    _keys.setStretch(own.rowId!, stretch.key);
  }

  static bool _isSameUse((Step, int) place, HermesToolCall call) {
    final (step, at) = place;
    final use = step.uses[at] as ToolStep;
    final (:name, :arguments) = unwrapCall(call.name, call.arguments);
    return use.tool == name && use.target == targetOf(arguments);
  }

  /// Whether what is known of the thought or of the text of [step] is how [row]
  /// begins.
  static bool _saysSame(Step step, HermesMessage row, {required int atLeast}) {
    bool isStartOf(String? seen, String? stored) =>
        seen != null &&
        stored != null &&
        seen.trim().length >= atLeast &&
        stored.trimLeft().startsWith(seen.trim());
    final (:thought, :text) = (thought: step.thought, text: step.text);
    return isStartOf(
          thought?.live?.text ?? thought?.text,
          row.storedReasoning,
        ) ||
        isStartOf(text?.live?.text ?? text?.text, row.storedText);
  }

  /// Leads rows in [groups] to the ids that [stretch] has. Not every end of a
  /// turn can be seen, so it can be more than one of them. Returns the number of
  /// their last row, or null when none was found.
  int? _link(Stretch stretch, List<RowGroup> groups) {
    final linked = <String>{};
    var isFound = false;
    int? last;
    for (final (index, (:rows, :isCutOff)) in groups.indexed) {
      if (isFound && _beginsAnew(rows.first)) break;
      final owner = _keys.stretchOf(rows.first.rowId);
      if (owner != null && owner != stretch.key) continue;
      final key = _keyOf(rows.first);
      final wasFound = isFound;
      isFound = isFound || key == stretch.key;
      for (final row in rows) {
        // It can tell what became of a call in the part before.
        if (wasFound && row.part == RowRole.toolResult) continue;
        final known = stretch.rowSteps[row.rowId];
        final step = known ?? _stepOf(stretch, row);
        if (step == null || !linked.add(step)) continue;
        if (!isFound && known == null) {
          final isStart = !isCutOff || key != null;
          final start = _startBefore(groups, index, stretch, row);
          _keys.setStretch(
            (start ?? (isStart ? rows.first : row)).rowId!,
            stretch.key,
          );
        }
        isFound = true;
        last = rows.last.rowId;
        if (known == null && step.isNotEmpty) _keys.setStep(row.rowId!, step);
        // A result can go to the part that made the call. Then the group begins
        // with the step behind it.
        if (row.part != RowRole.toolResult) break;
      }
      if (key == stretch.key) last = rows.last.rowId;
    }
    return last;
  }

  /// The first row of the turn that [stretch] is, when only a later step of it
  /// is known by [row], and that behind a note in `groups[index]`: what the user
  /// said to the turn was not seen, and what came before it belongs to the
  /// stretch as well.
  HermesMessage? _startBefore(
    List<RowGroup> groups,
    int index,
    Stretch stretch,
    HermesMessage row,
  ) {
    bool isNote(int index) => groups[index].rows.first.part == RowRole.steering;
    if (stretch.head != null || !isNote(index)) return null;
    final step = _callerOf(stretch, row)?.step.id ?? _stepOf(stretch, row);
    if (step == stretch.steps.first.id) return null;
    var start = index;
    while (start > 0 && isNote(start)) {
      start--;
    }
    final first = groups[start].rows.first;
    final isFree = _keys.stretchOf(first.rowId) == null;
    return isFree && first.part == RowRole.hiddenPrompt ? first : null;
  }

  /// Whether nothing before [row] can be of the same turn.
  static bool _beginsAnew(HermesMessage row) => switch (row.part) {
    RowRole.user || RowRole.wakeUp || RowRole.notice || RowRole.summary => true,
    _ => false,
  };

  /// What was seen of [stretch] says too little, but it began right after
  /// [previous], whose last row is [end].
  void _linkByPlace(
    Stretch? previous,
    Stretch stretch,
    List<HermesMessage> rows, {
    required int? end,
  }) {
    if (previous == null) return;
    var isBehind = false;
    for (final row in rows) {
      final id = row.rowId;
      final key = _keyOf(row);
      if (id == null || key == null) continue;
      final isNews = end == null ? isBehind : id > end;
      // A note belongs to the turn before it.
      if (isNews && row.part != RowRole.steering) {
        if (row.part == RowRole.hiddenPrompt) {
          _keys.setStretch(id, stretch.key);
        }
        return;
      }
      isBehind = isBehind || key == previous.key;
    }
  }

  /// The id of what [row] is in [stretch]. Null when it is not in there, and
  /// empty when it is but its id there does not count. It is told by the calls
  /// of its tools, by its answer, or by how it began.
  String? _stepOf(Stretch stretch, HermesMessage row) {
    final id = row.rowId;
    if (id == null) return null;
    switch (row.part) {
      case RowRole.toolResult:
        final callId = row.toolCallId;
        final place = stretch.calls[callId];
        if (place == null || !isUniqueCall(callId!)) return null;
        return place.$1.uses[place.$2].id;
      case RowRole.agent:
        if (_callerOf(stretch, row) case (:final step, :final isWhole)?) {
          return isWhole ? step.id : '';
        }
        final last = stretch.steps.lastOrNull;
        if (last?.text?.rowId == id) return last!.id;
        return _begins(stretch, row) ? stretch.steps.first.id : null;
      default:
        return null;
    }
  }

  /// The step of [stretch] that made a call of [row]. Without its first call, it
  /// got another name here, and a result alone says nothing about the step. Then
  /// it is not [isWhole].
  static ({Step step, bool isWhole})? _callerOf(
    Stretch stretch,
    HermesMessage row,
  ) {
    for (final (index, call) in row.toolCalls.indexed) {
      final place = stretch.calls[call.id];
      if (place == null || !_isSameUse(place, call)) continue;
      final isWhole = index == 0 && !stretch.strays.contains(call.id);
      return (step: place.$1, isWhole: isWhole);
    }
    return null;
  }

  /// Whether [row] is the first step of a turn that nobody typed. No name of
  /// such a turn is stored, so only its words can tell.
  static const int _telling = 12;

  static bool _begins(Stretch stretch, HermesMessage row) {
    final first = stretch.steps.firstOrNull;
    return first != null &&
        stretch.head == null &&
        _saysSame(first, row, atLeast: _telling);
  }
}
