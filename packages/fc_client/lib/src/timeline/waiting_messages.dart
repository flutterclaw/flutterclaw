import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../api/timeline.dart';
import '../ports/outbox.dart';
import 'key_book.dart';
import 'message_texts.dart';
import 'row_facts.dart';
import 'same_item.dart';
import 'waiting_message.dart';

/// Messages at the end of a chat that no turn has begun with: those this phone
/// is sending, those the machine keeps in its line, and those the machine took
/// but has not said anything about yet.
final class WaitingMessages {
  WaitingMessages({required this._keys, required this._file});

  final KeyBook _keys;
  final FileMaker _file;
  final List<WaitingMessage> _entries = [];
  List<UserMessage> _items = const [];

  /// In the order in which the machine will read them.
  List<UserMessage> get items => _items;

  /// Those that the machine has, or may have, under a name that is not known,
  /// with the last row before them.
  List<({UserMessage message, int? rowBefore})> get accepted => [
    for (final (index, entry) in _entries.indexed)
      if (entry.canHaveOtherName && entry.admission == null)
        (message: _items[index], rowBefore: entry.rowBefore),
  ];

  bool get isEmpty => _entries.isEmpty;

  bool contains(String id) =>
      _entries.any((entry) => entry.id == _keys.nameOf(id));

  /// Whether [rows] have every message that the machine took and that is not
  /// [pending] there any more.
  bool areIn(
    List<HermesMessage> rows, {
    required List<HermesAdmission> pending,
  }) {
    final taken = {
      for (final entry in _entries)
        if (entry.outgoing == null && !entry.isSteering) entry.id,
    };
    if (taken.isEmpty) return true;
    final said = rows.where((row) => row.part == RowRole.user);
    // Older servers do not say which message a row is.
    if (said.isNotEmpty && said.every((row) => row.submissionIds.isEmpty)) {
      return true;
    }
    taken
      ..removeAll([
        for (final admission in pending)
          if (admission.status != AdmissionStatus.finished)
            nameOf(admission, _keys),
      ])
      ..removeAll([
        for (final row in rows)
          for (final name in row.submissionIds) _keys.nameOf(name),
      ]);
    return taken.isEmpty;
  }

  /// Whether a turn began with [id] before, which the machine did not bring to
  /// its end. Then its row is an old one.
  bool hasBegun(String id) => _begun.contains(_keys.nameOf(id));
  void setBegun(String id) => _begun.add(id);
  final Set<String> _begun = {};

  /// The id of the message that [admission] is about.
  static String nameOf(HermesAdmission admission, KeyBook keys) =>
      keys.nameOf(admission.submissionId ?? 'admission:${admission.id}');

  /// Takes over what the outbox has. What left it since the last time was taken
  /// by the machine, and stays here until the machine shows what became of it,
  /// unless it is one of the [withdrawn]. The [lastRow] was there before what
  /// is new.
  void setOutgoing(
    List<Outgoing> outgoing, {
    required int mark,
    int? lastRow,
    Set<String> withdrawn = const {},
  }) {
    final ids = {for (final message in outgoing) message.id};
    for (final entry in _entries) {
      if (entry.outgoing != null && !ids.contains(entry.id)) {
        entry
          ..outgoing = null
          ..acceptedAt = mark;
      }
    }
    _entries.removeWhere(
      (entry) =>
          entry.outgoing == null &&
          entry.admission == null &&
          withdrawn.contains(entry.id),
    );
    for (final message in outgoing) {
      final id = _keys.nameOf(message.id);
      final known = _entries.where((entry) => entry.id == id).firstOrNull;
      if (known != null) {
        // The outbox lets go of a note a moment later.
        if (!known.isSteering) known.outgoing = message;
        continue;
      }
      _entries.add(
        WaitingMessage(
          id: id,
          text: message.message.text,
          at: message.createdAt,
          message: message.message,
          rowBefore: lastRow,
        )..outgoing = message,
      );
    }
    _publish();
  }

  /// Takes over the line of the machine, as `pending` lists it. While [isIdle]
  /// the first one is about to start.
  void setPending(
    List<HermesAdmission> pending, {
    required int mark,
    required bool isHeld,
    required bool isIdle,
  }) {
    final line = <WaitingMessage>[];
    for (final admission in pending) {
      if (admission.status == AdmissionStatus.finished) continue;
      final id = nameOf(admission, _keys);
      final known =
          _entries.where((entry) => entry.id == id).firstOrNull ??
          _returnedNote(admission);
      if (admission.status == AdmissionStatus.started) {
        // It is in the turn that runs, whose first event brings it, or it was
        // given to that turn as a note.
        known
          ?..admission = null
          ..acceptedAt ??= mark
          ..isGone = _begun.contains(id);
        if (admission.isSteering) {
          final note =
              known ?? WaitingMessage(id: id, text: admission.text ?? '');
          note
            ..isSteering = true
            ..isLost = false;
          if (known == null) _entries.add(note);
        }
        continue;
      }
      if (known == null &&
          (admission.isAutomatic ||
              admission.raw['display_kind'] == 'hidden')) {
        continue;
      }
      if (admission.status == AdmissionStatus.unknown) setBegun(id);
      line.add(
        (known ?? WaitingMessage(id: id, text: admission.text ?? ''))
          ..admission = admission
          ..outgoing = null
          // The turn ended before it read the note.
          ..isSteering = false
          ..isHeld = isHeld
          ..isNext = isIdle && !isHeld && line.isEmpty,
      );
    }
    for (final entry in _entries) {
      if (entry.admission != null && !line.contains(entry)) {
        // It left the line without a turn, so it was taken back.
        entry
          ..admission = null
          ..isGone = entry.outgoing == null && !entry.isSteering;
      }
    }
    final others = [
      for (final entry in _entries)
        if (!line.contains(entry) && !entry.isGone) entry,
    ];
    // What was given to the machine before comes first.
    _entries
      ..clear()
      ..addAll(others.where((entry) => entry.outgoing == null))
      ..addAll(line)
      ..addAll(others.where((entry) => entry.outgoing != null));
    _publish();
  }

  /// The note that [admission] is about: it came too late to be read, and is in
  /// the line under a name that the machine made for it.
  WaitingMessage? _returnedNote(HermesAdmission admission) {
    final text = admission.text?.trim();
    final note = _entries
        .where((entry) => entry.isNote || entry.isSteering)
        .where((entry) => entry.text.trim() == text)
        .firstOrNull;
    if (note == null) return null;
    _keys.setName(nameOf(admission, _keys), note.id);
    return note..isNote = false;
  }

  /// The message [id] is on its way to the turn that runs, or it turned out
  /// that it cannot get there. The answer can come later than what follows from
  /// it, and does not have to say under which name it is stored.
  void setNote(String id, {required bool isNote}) {
    final entry = _entries.where((e) => e.id == _keys.nameOf(id)).firstOrNull;
    if (entry == null) return;
    entry.isNote = isNote;
    _publish();
  }

  /// The message [id] is handed over to a machine that would not know it again,
  /// or was refused.
  void setUnclear(String id, {required bool isUnclear}) {
    final name = _keys.nameOf(id);
    for (final entry in _entries.where((entry) => entry.id == name)) {
      entry.isUnclear = isUnclear;
    }
  }

  /// The machine gave [id] to [turn], after [calls] calls of tools had come to
  /// their end. Null if that is not known yet: then this has to be called again.
  void markSteering(
    String id, {
    required int mark,
    required int? calls,
    String? turn,
  }) {
    final entry = _entries.where((e) => e.id == _keys.nameOf(id)).firstOrNull;
    // It can have come too late, and wait in the line since then.
    if (entry == null || entry.admission != null && !entry.isNote) return;
    entry
      ..isSteering = true
      ..turn = turn
      ..callsBefore = calls
      ..isEarly = calls == null
      ..admission = null
      ..outgoing = null
      ..acceptedAt = mark;
    _publish();
  }

  /// The notes that the agent reads before it goes on with [turn] after [calls]
  /// calls, in their order. A machine that [joinsNotes] makes one message of
  /// them.
  List<UserMessage> takeNotes({
    required String? turn,
    required int calls,
    required bool joinsNotes,
  }) {
    final notes = [
      for (final (index, entry) in _entries.indexed)
        if (entry.isReadAfter(calls, turn: turn)) _items[index],
    ];
    if (notes.isEmpty) return const [];
    _entries.removeWhere((entry) => entry.isReadAfter(calls, turn: turn));
    _publish();
    if (notes.length == 1 || !joinsNotes) return notes;
    final first = notes.first;
    for (final note in notes.skip(1)) {
      _keys.setName(note.id, first.id);
    }
    return [
      UserMessage(
        id: first.id,
        at: first.at,
        text: notes.map((note) => note.text).join('\n'),
        files: [for (final note in notes) ...note.files],
        origin: first.origin,
        wasSteering: true,
      ),
    ];
  }

  /// The notes that the agent may not have read, to be remembered. Give them
  /// back with [addNotes].
  List<JsonMap> get unreadNotes => [
    for (final entry in _entries)
      if (entry.isSteering) entry.noteToJson(),
  ];

  void addNotes(List<JsonMap> notes) {
    _entries.insertAll(0, [
      for (final json in notes)
        if (WaitingMessage.note(json) case final note
            when !_entries.any((entry) => entry.id == note.id))
          note,
    ]);
    _publish();
  }

  /// Whether nobody knows what became of the note [id]. It is an ordinary
  /// message again then, which can be sent.
  bool releaseLost(String id) {
    final name = _keys.nameOf(id);
    final entry = _entries.where((entry) => entry.id == name).firstOrNull;
    if (entry == null || !entry.isLost) return false;
    entry.isLost = entry.isSteering = false;
    return true;
  }

  /// The message a turn begins with: the one with [id], or an earlier one that
  /// says the same [text], for servers that do not repeat the id.
  UserMessage? take({String? id, String? text}) {
    final name = id == null ? null : _keys.nameOf(id);
    var index = _entries.indexWhere((entry) => entry.id == name);
    if (index < 0 && text != null) {
      index = _entries.indexWhere(
        (entry) =>
            (name == null || entry.isNote || entry.isSteering) &&
            entry.canHaveOtherName &&
            entry.text.trim() == text.trim(),
      );
    }
    if (index < 0) return null;
    final item = _items[index];
    _entries.removeAt(index);
    _publish();
    return item;
  }

  /// An older page brought [calls] more of the turn that the notes are for.
  void addCalls(int calls) {
    for (final entry in _entries) {
      if (entry.callsBefore case final before?) {
        entry.callsBefore = before + calls;
      }
    }
  }

  /// Several messages became one that says [text].
  void removePartsOf(String text) {
    _entries.removeWhere(
      (entry) =>
          entry.outgoing == null &&
          entry.text.trim().isNotEmpty &&
          text.contains(entry.text.trim()),
    );
    _publish();
  }

  void remove(String id) {
    final name = _keys.nameOf(id);
    final before = _entries.length;
    _entries.removeWhere((entry) => entry.id == name);
    if (_entries.length != before) _publish();
  }

  /// The message left the line of the machine. It stays when this phone is
  /// sending it again.
  void removeAdmission(String admissionId) {
    for (final entry in _entries) {
      if (entry.admission?.id != admissionId) continue;
      entry
        ..admission = null
        ..isGone = entry.outgoing == null;
    }
    _entries.removeWhere((entry) => entry.isGone);
    _publish();
  }

  /// Some of them have their place in the chat now.
  void dropShown(bool Function(String id) shown) {
    final before = _entries.length;
    _entries.removeWhere((entry) => shown(_keys.nameOf(entry.id)));
    if (_entries.length != before) _publish();
  }

  /// The machine showed everything it had at [mark], with the messages named
  /// [shown]. In the last turn, which is [turn] if one runs, the agent read notes
  /// for the last time after [calls] calls of tools. What it took before and
  /// neither shows nor keeps in its line does not exist any more. The user learns
  /// that of a note, because nobody took it back, but not before all of the turn
  /// that ended last, at [endedAt], is there.
  void reconcile(
    bool Function(String id) shown, {
    required int mark,
    required int calls,
    required bool isRunning,
    required int endedAt,
    String? turn,
  }) {
    final before = _entries.length;
    var hasLost = false;
    _entries.removeWhere((entry) {
      if (shown(_keys.nameOf(entry.id))) return true;
      final wasThere = (entry.acceptedAt ?? mark) < mark;
      final isForThis = isRunning && entry.isFor(turn);
      if (isForThis && (wasThere || entry.callsBefore == null)) {
        entry.waitsFor(calls);
      }
      final isOver =
          entry.outgoing == null &&
          entry.admission == null &&
          !isForThis &&
          wasThere;
      if (isOver && entry.isSteering && endedAt <= mark) {
        entry.isLost = hasLost = true;
      }
      return isOver && !entry.isSteering;
    });
    if (hasLost || _entries.length != before) _publish();
  }

  void _publish() {
    final before = {for (final item in _items) item.id: item};
    _items = [
      for (final entry in _entries)
        keepItem(before[entry.id], _itemOf(entry)) as UserMessage,
    ];
  }

  UserMessage _itemOf(WaitingMessage entry) {
    final message = entry.message;
    final content = message != null
        ? (text: message.text, files: message.files)
        : userText(entry.text, anchor: entry.id, file: _file);
    return UserMessage(
      id: entry.id,
      at: entry.at,
      text: content.text,
      files: content.files,
      send: entry.state,
      origin: message == null ? entry.admission?.clientName : null,
      wasSteering: entry.isSteering || entry.isNote,
    );
  }
}
