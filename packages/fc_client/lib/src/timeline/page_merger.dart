import 'dart:math';

import 'package:collection/collection.dart';
import 'package:fc_hermes/fc_hermes.dart';

import 'key_book.dart';
import 'message_texts.dart';
import 'row_facts.dart';
import 'row_matching.dart';
import 'row_reader.dart';
import 'stretch.dart';
import 'stretch_list.dart';
import 'stretch_merge.dart';
import 'stretch_split.dart';
import 'turn_tracker.dart';
import 'waiting_messages.dart';
import 'word_matching.dart';

/// Brings rows of the machine together with what is on the screen.
final class PageMerger {
  PageMerger({
    required this._stretches,
    required this._tracker,
    required this._waiting,
    required this._keys,
    required FileMaker file,
  }) {
    _reader = RowReader(keys: _keys, file: file);
    _words = WordMatching(keys: _keys, reader: _reader, file: file);
    _matching = RowMatching(keys: _keys, reader: _reader, words: _words);
  }

  final StretchList _stretches;
  final TurnTracker _tracker;
  final WaitingMessages _waiting;
  final KeyBook _keys;
  late final RowReader _reader;
  late final RowMatching _matching;
  late final WordMatching _words;

  /// Events of the turn that runs were missed, so the next rows decide whether
  /// it can go on as it is.
  bool isUncertain = false;

  /// It cannot go on, whatever the rows say.
  bool isLost = false;

  /// The last row that was known when somebody took the end of the chat away.
  /// Until rows are read back to something older, nobody can tell how much of
  /// what is here is gone.
  int? _rewoundFrom;

  void wasRewound() => _rewoundFrom ??= _stretches.lastRow;

  /// Whether [rows] continue what is here, so that nothing is missing between
  /// them and what stays. When the turn that runs here [isOver] on the machine,
  /// its rows have to be among them.
  bool reaches(List<HermesMessage> page, {bool isOver = false}) {
    final rows = page.skipWhile(_isSummary).toList();
    final first = rows.firstOrNull?.rowId;
    if (first == null) return true;
    if (_rewoundFrom case final last? when first > last) return false;
    final isKnown = _stretches.placeOf(first) != null;
    if (!isKnown && !_matching.hasStart(rows)) return false;
    // What was only watched can lack something, so rows have to replace it. A
    // note that was not seen has its place somewhere in the turn that runs.
    final needsRunning = isOver || isUncertain || _hasNewNote(rows);
    final watched = _stretches.oldestFirst
        .where((s) => s.changedAt != null || needsRunning && s.isRunning)
        .firstOrNull;
    if (watched != null) {
      // Events can have told what comes before its rows.
      final isWhole =
          !watched.isCutOff &&
          watched.rows.any((row) => row.rowId == first) &&
          _matching.hasStart([watched.rows.first]);
      if (!isWhole && !_matching.finds(watched, rows)) return false;
    }
    if (_stretches.firstRow == null || isKnown) return true;
    // Something can be missing before a row in the middle of a turn.
    if (!_matching.hasStart([rows.first])) return false;
    final next = _stretches
        .from(_stretches.countBefore(first))
        .where((stretch) => !stretch.isSummary)
        .firstOrNull;
    final start = next?.firstRow;
    return start != null && first <= start;
  }

  bool _hasNewNote(List<HermesMessage> rows) {
    final notes = _matching.notesIn(rows).toSet();
    if (notes.isEmpty) return false;
    return !_stretches.oldestFirst
        .map((stretch) => stretch.key)
        .toSet()
        .containsAll(notes);
  }

  /// The number of a summary says when it was made, and nothing about its place:
  /// that is right before the row behind it.
  static bool _isSummary(HermesMessage row) => row.part == RowRole.summary;

  void showEnd(
    List<HermesMessage> rows, {
    required bool isStart,
    required int asOf,
  }) {
    final first = rows.skipWhile(_isSummary).firstOrNull?.rowId;
    // Nothing is before the start, so what is here of that is gone.
    final place = isStart ? null : _stretches.placeOf(first);
    var from =
        place?.$1 ??
        (!isStart && reaches(rows) ? _stretches.countBefore(first) : 0);
    // Those that are shown already come again, but the page can begin with the
    // last of several.
    final summaries = {for (final row in rows.takeWhile(_isSummary)) row.rowId};
    final before = [
      if (place != null)
        for (final row in _stretches[from].rows.take(place.$2))
          if (!summaries.contains(row.rowId)) row,
    ];
    final isCutOff = place == null ? !isStart : _stretches[from].isCutOff;
    while (before.isEmpty &&
        from > 0 &&
        _stretches[from - 1].isSummary &&
        _stretches[from - 1].rows.any((row) => summaries.contains(row.rowId))) {
      from--;
    }
    final shown = _stretches.from(from);
    shown.forEach(_matching.pin);
    if (isUncertain) _matching.linkLast(_tracker.live?.stretch, rows);
    _words.link(shown, rows, waiting: _waiting.accepted);
    final all = [...before, ...rows];
    _matching.linkWatched(
      shown,
      all,
      before: from == 0 ? null : _stretches[from - 1],
    );
    final next = _reader.read(
      all,
      isStart: !isCutOff,
      before: _stretches.oldestFirst.take(from).toList(),
    );
    _replace(from, shown, next, asOf: asOf);
    _stretches.knowEnd(rows);
    _rewoundFrom = null;
  }

  /// The part of [rows] that comes before everything that is here.
  List<HermesMessage> unseenBefore(List<HermesMessage> rows) {
    final known = rows.indexWhere(
      (row) => _stretches.placeOf(row.rowId) != null,
    );
    if (known >= 0) return rows.sublist(0, known);
    final first = _stretches.firstRow;
    final last = rows.lastWhereOrNull((row) => !_isSummary(row))?.rowId;
    return first == null || last == null || last < first ? rows : const [];
  }

  void showOlder(List<HermesMessage> rows, {required bool isStart}) {
    if (rows.isEmpty) return;
    // The first turn can have begun on the page that comes now, and a summary
    // can stand in the middle of it. What it did there matters behind its notes.
    final first = _stretches.oldestFirst.takeWhile((s) => s.isSummary).length;
    final shown = [
      ..._stretches.oldestFirst.take(first + 1),
      ..._stretches.oldestFirst.skip(first + 1).takeWhile((s) => s.isNote),
    ];
    shown.forEach(_matching.pin);
    _words.link(shown, rows, waiting: _waiting.accepted);
    final all = [...rows, for (final stretch in shown) ...stretch.rows];
    _matching.linkWatched(shown, all);
    final next = _reader.read(
      all,
      isStart: isStart,
      behind: _stretches.oldestFirst.skip(shown.length).toList(),
    );
    // What was seen after the last rows is not in the older ones.
    _replace(0, shown, next, asOf: -1);
    _tellOfUses();
  }

  /// A turn that failed after others had their say is not sent again when the
  /// page that came now shows what it did before.
  void _tellOfUses() {
    final withUses = <String>{};
    for (final stretch in [..._stretches.oldestFirst]) {
      final turn = stretch.turnId;
      if (turn == null) continue;
      if (stretch.hadUses) {
        withUses.add(turn);
      } else if (withUses.contains(turn)) {
        stretch.followUses();
        _stretches.touch(stretch);
      }
    }
  }

  /// Puts [next] where [shown] was, which starts at [from].
  void _replace(
    int from,
    List<Stretch> shown,
    List<Stretch> next, {
    required int asOf,
  }) {
    final byKey = {for (final stretch in next) stretch.key: stretch};
    final result = <Stretch>[...next];
    final parts = _split(shown, next);
    final lost = isUncertain ? _checkTrack(parts, byKey) : const <Stretch>[];
    for (final (index, old) in parts.indexed) {
      final stored = byKey[old.key];
      final changedAt = old.changedAt;
      final isNewer = old.isRunning || (changedAt != null && changedAt > asOf);
      if (stored == null) {
        // What the machine asked or remarked before any message was here.
        if (old.isOnlyRemarks && next.isNotEmpty) {
          mergePart(next.last, old);
          continue;
        }
        // The machine had not stored it yet when it answered.
        final isKept = isNewer || lost.contains(old);
        if (!isKept) {
          final whole = _ownerOf(old.rows.firstOrNull, next);
          if (whole != null) mergePart(whole, old);
          continue;
        }
        // What runs without a row is newer than all of them.
        final isLast = old.isRunning && old.rows.isEmpty && !old.isNote;
        result.insert(
          isLast ? result.length : _behind(result, parts, index),
          isNewer ? old : old.emptied(),
        );
        continue;
      }
      if (isNewer) {
        completeStretch(old, stored);
        result[result.indexOf(stored)] = old;
      } else {
        mergeStretch(stored, old);
      }
    }
    final later = _stretches.from(from + shown.length);
    _stretches.replace(from, shown.length, result);
    // The machine went on with an old message after others had their say.
    final said = {for (final stretch in result) ?stretch.head?.id};
    for (final stretch in later.where((s) => said.contains(s.head?.id))) {
      stretch.head = null;
      _stretches.touch(stretch);
    }
    // Rows can end or begin between a note and what it was said to.
    for (var i = max(1, from); i <= from + result.length; i++) {
      if (i == _stretches.length) break;
      final before = _stretches[i - 1];
      if (before.goesOn || !before.goesOnIn(_stretches[i])) continue;
      before.goesOn = true;
      _stretches.touch(before);
    }
  }

  static Stretch? _ownerOf(HermesMessage? row, List<Stretch> stretches) =>
      row == null
      ? null
      : stretches.firstWhereOrNull(
          (stretch) => stretch.rows.any((other) => other.rowId == row.rowId),
        );

  /// Parts what was watched where [stored] has a note of the user or the end of
  /// a turn that was not seen.
  List<Stretch> _split(List<Stretch> shown, List<Stretch> stored) {
    final result = <Stretch>[];
    final known = {for (final stretch in shown) stretch.key};
    for (final stretch in shown) {
      var last = stretch;
      result.add(last);
      var index = stored.indexWhere((other) => other.key == last.key);
      while (index >= 0 && index < stored.length - 1 && last.isWatched) {
        final behind = stored[index + 1];
        if (known.contains(behind.key)) break;
        if (!stored[index].goesOn && !last.hasStepOf(behind)) break;
        final next = Stretch(
          behind.key,
          head: behind.head,
          at: behind.at,
          turn: behind.turn,
        );
        splitStretch(last, next, stored: stored[index]);
        final live = _tracker.live;
        if (live != null && identical(live.stretch, last)) live.moveTo(next);
        result.add(last = next);
        index++;
      }
    }
    placeSteps(result, stored);
    return result;
  }

  /// Gives up the turn that runs, at the end of [shown], when it lacks
  /// something that is [stored]. Returns its stretches if so.
  List<Stretch> _checkTrack(List<Stretch> shown, Map<String, Stretch> stored) {
    final live = _tracker.live?.stretch;
    var from = live == null ? 0 : shown.indexOf(live);
    // These are older rows.
    if (from < 0) return const [];
    final isLost = this.isLost;
    isUncertain = this.isLost = false;
    if (live == null) return const [];
    while (from > 0 && shown[from - 1].goesOn) {
      from--;
    }
    final turn = shown.sublist(from);
    final isWhole = turn.every((part) => part.covers(stored[part.key]));
    if (isWhole && !isLost) return const [];
    _tracker.giveUp(turn);
    return turn;
  }

  /// Behind the turn that came before `shown[index]`, behind the notes to that
  /// which nobody read, and behind a summary of it.
  static int _behind(List<Stretch> result, List<Stretch> shown, int index) {
    for (var i = index - 1; i >= 0; i--) {
      var place = result.indexWhere((s) => s.key == shown[i].key);
      if (place < 0) continue;
      do {
        place++;
      } while (place < result.length &&
          (result[place].isUnanswered || result[place].isSummary));
      return place;
    }
    return result.length;
  }

  List<HermesMessage> lastRows(int limit) {
    final kept = <Stretch>[];
    var count = 0;
    for (final stretch in _stretches.newestFirst) {
      count += stretch.rows.length;
      if (count > limit && kept.isNotEmpty) break;
      kept.insert(0, stretch);
    }
    kept.forEach(_matching.pin);
    var rows = [for (final stretch in kept) ...stretch.rows];
    if (rows.length > limit) rows = rows.sublist(rows.length - limit);
    final first = kept.where((stretch) => stretch.rows.isNotEmpty).firstOrNull;
    // Whoever reads them again does not know what was before them.
    if (first != null && (!first.isNamed || rows.length == limit)) {
      _matching.pinRows(first, rows);
    }
    return rows;
  }
}
