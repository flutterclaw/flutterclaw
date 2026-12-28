import 'dart:math';

import 'package:collection/collection.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../api/timeline.dart';
import 'item_list.dart';
import 'same_item.dart';
import 'stretch.dart';

/// The stretches of a chat from old to new, and their items as one list.
final class StretchList {
  final List<Stretch> _all = [];

  /// Items of the stretches before [_frontCount], shared by all lists that were
  /// made.
  List<TimelineItem> _front = [];
  int _frontCount = 0;

  /// Where the to-do list is shown.
  Stretch? _todoOwner;

  Iterable<Stretch> get oldestFirst => _all;
  Iterable<Stretch> get newestFirst => _all.reversed;
  Stretch? get first => _all.firstOrNull;
  Stretch? get last => _all.lastOrNull;
  int get length => _all.length;
  bool get isEmpty => _all.isEmpty;
  Stretch operator [](int index) => _all[index];

  /// All items as they are now, with [behind] at the end.
  ItemList itemsWith(List<TimelineItem> behind) {
    while (_frontCount < _all.length - 1 && _all[_frontCount].isSettled) {
      _front.addAll(_all[_frontCount++].items);
    }
    return ItemList(_front, [
      for (var i = _frontCount; i < _all.length; i++) ..._all[i].items,
      ...behind,
    ]);
  }

  void _changedFrom(int index) {
    if (index >= _frontCount) return;
    _front = [];
    _frontCount = 0;
  }

  void add(Stretch stretch) => _all.add(stretch);

  List<Stretch> from(int index) => _all.sublist(index);

  /// Puts [next] where the [count] stretches from [index] on were.
  void replace(int index, int count, List<Stretch> next) {
    _all.replaceRange(index, index + count, next);
    _changedFrom(index);
    _placeResults();
    placeTodos();
  }

  /// A machine that was started again says what became of the calls it had made.
  /// By then something else can have been said.
  void _placeResults() {
    for (final stretch in _all.where((s) => s.strays.isNotEmpty).toList()) {
      for (final callId in [...stretch.strays]) {
        final owner = ownerOf(callId);
        if (owner == null) continue;
        owner.takeResult(callId, stretch);
        touch(owner);
        touch(stretch);
      }
      // The turn that goes on there gets its place when it says something.
      if (stretch.isEmpty && !stretch.isRunning) _all.remove(stretch);
    }
  }

  /// Where the call [callId] was made.
  Stretch? ownerOf(String callId) {
    for (final stretch in _all.reversed) {
      if (stretch.calls.containsKey(callId) &&
          !stretch.strays.contains(callId)) {
        return stretch;
      }
    }
    return null;
  }

  /// Nearly always one of the last, so the search is short.
  int indexOf(Stretch stretch) => _all.lastIndexOf(stretch);

  /// Call this after a change of [stretch].
  void touch(Stretch stretch) {
    stretch.touch();
    if (_frontCount == 0) return;
    final index = indexOf(stretch);
    if (index >= 0) _changedFrom(index);
  }

  /// The place of the row with [id]: its stretch, and its position in there.
  (int, int)? placeOf(int? id) {
    if (id == null) return null;
    for (var i = _all.length - 1; i >= 0; i--) {
      final index = _all[i].rows.lastIndexWhere((known) => known.rowId == id);
      if (index >= 0) return (i, index);
    }
    return null;
  }

  bool hasKey(String key) => _all.any((stretch) => stretch.key == key);

  /// Whether a part of the turn that began with [message] is here.
  bool hasTurn(String message) => _all.any(
    (stretch) =>
        stretch.key == message ||
        stretch.turn == message ||
        stretch.head?.id == message,
  );

  /// The first stretch of the turn that ends with [last]. A note to the agent
  /// starts another stretch of the same turn.
  Stretch startOfTurn(Stretch last) {
    var index = indexOf(last);
    if (index < 0) return last;
    while (index > 0 && _all[index].isNote) {
      index--;
    }
    return _all[index];
  }

  /// The stretches of the turn that began with [message].
  Iterable<Stretch> turnOf(String message) {
    final index = _all.indexWhere(
      (stretch) => stretch.key == message || stretch.head?.id == message,
    );
    if (index < 0) return const [];
    final behind = _all.skip(index + 1).takeWhile((stretch) => stretch.isNote);
    return [_all[index], ...behind];
  }

  /// Whether the turn that ends with [last] is over, so that what follows
  /// without a word of the user is something new.
  bool isTurnOver(Stretch last) {
    // Rows do not tell that a turn was stopped before it said anything, unless
    // there is a note behind it that nobody read.
    if (!last.isUnanswered) return last.hasEnding;
    var index = indexOf(last);
    while (index > 0 && _all[index].isUnanswered && !_all[index].isOver) {
      index--;
    }
    return _all[index].hasEnding || _all[index].isOver;
  }

  /// Whether the turn that ends with [last] is another one than [turnId]. Where
  /// nobody says of which turn something is, it is so when that is over. No turn
  /// goes on in a summary.
  bool isOther(Stretch last, {String? turnId}) {
    if (last.isSummary) return true;
    return turnId != null && last.turnId != null
        ? last.turnId != turnId
        : isTurnOver(last);
  }

  /// Takes [entries] as the to-do list of the chat.
  bool setTodos(List<TodoEntry> entries, {Stretch? changedIn}) {
    final owner = changedIn ?? _todoOwner ?? last;
    if (owner == null) return false;
    owner.latestTodos = entries;
    return placeTodos();
  }

  /// Shows the to-do list in the last stretch that changed it, and nowhere
  /// else. Returns whether that changed anything.
  bool placeTodos() {
    Stretch? owner;
    for (final stretch in _all.reversed) {
      if (stretch.latestTodos == null) continue;
      owner = stretch;
      break;
    }
    final before = _todoOwner;
    _todoOwner = owner;
    var changed = false;
    if (before != null && !identical(before, owner) && before.todos != null) {
      before.todos = null;
      touch(before);
      changed = true;
    }
    return owner != null && _show(owner) || changed;
  }

  bool _show(Stretch owner) {
    final entries = owner.latestTodos!;
    final known = owner.todos;
    if (entries.isEmpty
        ? known == null
        : known != null && areSameTodos(known.entries, entries)) {
      return false;
    }
    owner.todos = entries.isEmpty
        ? null
        : TodoList(id: 'todos', at: owner.at, entries: entries);
    touch(owner);
    return true;
  }

  /// The row before which older ones are missing. Summaries can stand in front
  /// of it, whose numbers are higher.
  int? get firstRow {
    for (final stretch in _all) {
      if (stretch.isSummary) continue;
      if (stretch.rows.firstOrNull case final row?) return row.rowId;
    }
    return null;
  }

  /// The last row that is known. Rows are numbered in the order in which they
  /// were stored.
  int? get lastRow {
    for (final stretch in _all.reversed) {
      if (stretch.lastRow case final row?) return max(row, _end ?? 0);
    }
    return _end;
  }

  /// The last row that was read. There can be nothing to see of it.
  int? _end;

  /// [rows] were read, the end of the chat.
  void knowEnd(List<HermesMessage> rows) =>
      _end = rows.map((row) => row.rowId).nonNulls.maxOrNull ?? _end;

  /// The number of the last row in front of [stretch], as far as it is known.
  int? lastRowBefore(Stretch stretch) {
    for (var i = indexOf(stretch) - 1; i >= 0; i--) {
      if (_all[i].lastRow case final row?) return row;
    }
    return null;
  }

  /// How many stretches are over before the row [first].
  int countBefore(int? first) {
    if (first == null) return 0;
    var count = _all.length;
    while (count > 0) {
      final last = _all[count - 1].lastRow;
      if (last != null && last < first) break;
      count--;
    }
    return count;
  }

  UserMessage? messageOf(String id) {
    for (final stretch in _all.reversed) {
      if (stretch.head case final UserMessage message when message.id == id) {
        return message;
      }
    }
    return null;
  }

  /// Changes the message with [id], if it is here.
  void changeMessage(String id, UserMessage Function(UserMessage) change) {
    for (final stretch in _all.reversed) {
      if (stretch.head case final UserMessage message when message.id == id) {
        stretch.head = keepItem(message, change(message));
        if (!identical(stretch.head, message)) touch(stretch);
        return;
      }
    }
  }

  /// The number of the last row that belongs to the item [id], up to which a
  /// copy of the chat goes.
  int? lastRowOf(String id) {
    for (final stretch in _all.reversed) {
      if (!stretch.items.any((item) => item.id == id)) continue;
      return stretch.head?.id == id
          ? stretch.rows.firstOrNull?.rowId
          : stretch.rows.lastOrNull?.rowId;
    }
    return null;
  }

  /// The last thing the user said, notes to a running turn aside.
  UserMessage? get lastMessage {
    for (final stretch in _all.reversed) {
      if (stretch.head case final UserMessage message
          when !message.wasSteering) {
        return message;
      }
    }
    return null;
  }
}
