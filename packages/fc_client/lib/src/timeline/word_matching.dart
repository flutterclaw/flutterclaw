import 'package:fc_hermes/fc_hermes.dart';

import '../api/timeline.dart';
import 'key_book.dart';
import 'message_texts.dart';
import 'row_facts.dart';
import 'row_reader.dart';
import 'stretch.dart';

/// Something the user said whose row is not known, with the key of its stretch
/// and the last row that was there before it.
typedef _Said = ({String key, UserMessage message, int after, bool isWaiting});

/// Finds the rows of messages by their words. Machines do not always say which
/// message a row is about: older ones store no ids, and a note to a running
/// turn can get a name that the machine made up.
final class WordMatching {
  const WordMatching({
    required this._keys,
    required this._reader,
    required this._file,
  });

  final KeyBook _keys;
  final RowReader _reader;
  final FileMaker _file;

  /// Looks in [rows] for the messages in [shown], and for those that are
  /// [waiting], each of them after the last row that was there before it.
  void link(
    List<Stretch> shown,
    List<HermesMessage> rows, {
    List<({UserMessage message, int? rowBefore})> waiting = const [],
  }) {
    final unknown = <_Said>[
      for (final stretch in shown)
        if (stretch.head case final UserMessage message
            when message.rowId == null)
          (key: stretch.key, message: message, after: 0, isWaiting: false),
      for (final (:message, :rowBefore) in waiting)
        (
          key: message.id,
          message: message,
          after: rowBefore ?? 0,
          isWaiting: true,
        ),
    ];
    if (unknown.isEmpty) return;
    final known = {
      for (final stretch in shown)
        for (final row in stretch.rows) ?row.rowId,
    };
    final candidates = [
      for (final row in rows)
        if (row.part == RowRole.user || row.part == RowRole.steering)
          if (row.rowId case final id? when !known.contains(id)) row,
    ];
    // Some rows do say it.
    final told = {for (final row in candidates) _reader.idOf(row)};
    final ids = {for (final said in unknown) said.message.id};
    candidates.removeWhere((row) => ids.contains(_reader.idOf(row)));
    unknown.removeWhere((said) => told.contains(said.message.id));

    final notes = [
      for (final said in unknown)
        if (said.message.wasSteering) said,
    ];
    for (final row in candidates) {
      if (row.part == RowRole.steering) _linkNotes(row, notes);
    }
    for (final said in unknown.reversed) {
      final isNote = said.message.wasSteering;
      if (isNote && !(said.isWaiting && notes.contains(said))) continue;
      final index = candidates.lastIndexWhere(
        (row) =>
            row.part == RowRole.user &&
            // A note that came too late became a message of its own.
            (isNote || row.submissionIds.isEmpty) &&
            row.rowId! > said.after &&
            _wordsOf(row) == said.message.text.trim(),
      );
      if (index >= 0) _name(candidates.removeAt(index), said);
    }
  }

  /// Finds those of [notes] that [row] is about, and takes them away. All notes
  /// that the agent read together can be one row, with those of others.
  void _linkNotes(HermesMessage row, List<_Said> notes) {
    final words = _wordsOf(row);
    final parts = [
      for (final note in notes)
        if (row.rowId! > note.after &&
            _hasPart(words, note.message.text.trim()))
          note,
    ];
    if (parts.isEmpty) return;
    final whole = parts
        .where((note) => note.message.text.trim() == words)
        .firstOrNull;
    final first = whole ?? parts.first;
    _name(row, first);
    notes.remove(first);
    if (whole != null) return;
    for (final other in parts.skip(1)) {
      _keys.setName(other.message.id, first.message.id);
      notes.remove(other);
    }
  }

  /// From now on [row] leads to what was [said].
  void _name(HermesMessage row, _Said said) {
    final id = said.message.id;
    if (row.submissionIds.firstOrNull case final sent?) _keys.setName(sent, id);
    _keys.setMessage(row.rowId!, id);
    if (!said.isWaiting) _keys.setStretch(row.rowId!, said.key);
  }

  /// Whether [message] can be what is in [row], or a part of that.
  bool says(HermesMessage row, UserMessage message) {
    final words = _wordsOf(row);
    final wanted = message.text.trim();
    return message.wasSteering ? _hasPart(words, wanted) : words == wanted;
  }

  /// Whether the lines of [part] are in [words], in their order. When the agent
  /// read several notes together, those of others can stand between ours.
  static bool _hasPart(String words, String part) {
    final lines = words.split('\n').iterator;
    return part.split('\n').every((wanted) {
      while (lines.moveNext()) {
        if (lines.current == wanted) return true;
      }
      return false;
    });
  }

  String _wordsOf(HermesMessage row) =>
      userText(row.storedText, anchor: '', file: _file).text;
}
