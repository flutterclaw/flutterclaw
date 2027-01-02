import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../api/timeline.dart';
import 'key_book.dart';
import 'live_turn.dart';
import 'message_texts.dart';
import 'step_changes.dart';
import 'step_names.dart';
import 'step_writer.dart';
import 'stretch.dart';
import 'stretch_list.dart';
import 'tool_facts.dart';
import 'turn_starts.dart';
import 'waiting_messages.dart';

/// Follows the turn that runs: where it goes in the chat, which notes it reads,
/// and when it is over.
final class TurnTracker {
  TurnTracker({
    required this._stretches,
    required this._waiting,
    required this._keys,
    required this._file,
    required this._clock,
  }) : _starts = TurnStarts(
         stretches: _stretches,
         waiting: _waiting,
         keys: _keys,
         file: _file,
         clock: _clock,
       );

  final StretchList _stretches;
  final WaitingMessages _waiting;
  final KeyBook _keys;
  final FileMaker _file;
  final Clock _clock;
  final TurnStarts _starts;

  /// The turn that runs.
  LiveTurn? get live => _live;
  LiveTurn? _live;

  /// The next turn that begins is told again from its start.
  bool _isRetold = false;

  /// The stretch of the turn that ran before it was told again.
  Stretch? _restarted;

  /// While a turn is written again: which notes followed after which call.
  final Map<String, List<Stretch>> _knownNotes = {};

  /// The machine is the gateway of this app. It keeps notes apart that the agent
  /// reads together, and stores nothing about a turn that was stopped before it
  /// said anything.
  bool isOwnGateway = false;

  /// Counts what happened, to tell what an answer of the machine can know.
  int get mark => _mark;
  int _mark = 0;

  /// When the turn that runs was heard of last.
  int _followedAt = 0;

  int? _endedGeneration;

  /// When the last turn that is over ended, as far as somebody saw that. Rows
  /// that were asked for before do not have all of it.
  int get endedAt => _endedAt;
  int _endedAt = 0;

  /// Something changed that rows asked for before cannot have.
  int countUp() => ++_mark;

  /// Whether the turn with the number [generation] is known to have ended.
  bool isOver(int? generation) {
    if (generation == null) return false;
    final current = _live?.generation;
    if (current != null) return generation < current;
    final ended = _endedGeneration;
    return ended != null && generation <= ended;
  }

  /// Applies an event about the work of the agent. Returns whether an item
  /// changed.
  bool apply(HermesEvent event, int? generation) {
    final live = _live;
    if (live == null || isOver(generation)) return false;
    if (_ownerOf(event, live) case final owner?) {
      live.hadOldCall();
      final hasChanged =
          event is ToolCompleteEvent &&
          StepWriter(owner, _file).toolDone(event) != null;
      if (hasChanged) _stretches.touch(owner);
      return hasChanged;
    }
    final hasEnded = event is AgentStepEvent && live.endTools();
    final hasNotes = _reads(event) && live.isBetweenSteps && _readNotes(live);
    final hasChanged = live.apply(event);
    return hasEnded || hasNotes || hasChanged;
  }

  /// Where the call that [event] is about was made, if not in the stretch of
  /// [live]. A machine that was started again says what became of the calls it
  /// had made before.
  Stretch? _ownerOf(HermesEvent event, LiveTurn live) {
    final callId = switch (event) {
      ToolStartEvent(:final callId) => callId,
      ToolCompleteEvent(:final callId) => callId,
      _ => null,
    };
    if (callId == null ||
        !isUniqueCall(callId) ||
        live.stretch.calls.containsKey(callId)) {
      return null;
    }
    return _stretches.ownerOf(callId);
  }

  /// Whether the model has gone on after its tools when [event] comes.
  static bool _reads(HermesEvent event) =>
      event is AgentStepEvent ||
      event is ReasoningStartedEvent ||
      event is ReasoningDeltaEvent ||
      event is MessageDeltaEvent;

  // The beginning of a turn.

  bool begin(MessageStartEvent event, int? generation, String? admissionId) {
    final isRetold = _isRetold;
    _isRetold = false;
    if (isOver(generation)) return false;
    final live = _live;
    if (live != null) {
      final isSame =
          (event.turnId != null && event.turnId == live.turnId) ||
          (live.turnId == null &&
              (generation == null || live.generation == generation));
      if (isSame) {
        live
          ..turnId = event.turnId ?? live.turnId
          ..generation = generation ?? live.generation
          ..admissionId = admissionId ?? live.admissionId
          ..begins(tellsOldCalls: isOwnGateway);
        return false;
      }
      // Its end was missed.
      stop();
    }
    final isNamed =
        (event.displayText ?? event.userText) != null ||
        event.attachmentRefs.isNotEmpty ||
        event.submissionId != null;
    final name = event.turnId ?? '$generation';
    final stretch = isNamed
        ? _starts.stretchFor(
            event,
            name,
            turnId: _told(event.turnId),
            restarted: _restarted,
            empty: isRetold ? _emptyFrom : null,
          )
        : _starts.headless(name, turnId: _told(event.turnId));
    _restarted = null;
    _run(
      stretch,
      turnId: event.turnId,
      generation: generation,
      admissionId: admissionId,
      tellsOldCalls: isOwnGateway,
    );
    return true;
  }

  /// The [turnId] of an event, if the rows say it as well.
  String? _told(String? turnId) => isOwnGateway ? turnId : null;

  void _run(
    Stretch stretch, {
    String? turnId,
    int? generation,
    String? admissionId,
    bool tellsOldCalls = false,
  }) {
    _followedAt = countUp();
    final told = _told(turnId);
    if (told != null) stretch.turnId = told;
    final from = _stretches.indexOf(_stretches.startOfTurn(stretch));
    _live = LiveTurn(
      stretch: stretch,
      earlier: [
        ..._stretches.from(from)..removeLast(),
        // Before others had their say.
        if (told != null)
          ..._stretches.oldestFirst
              .take(from)
              .where((other) => other.turnId == told),
      ],
      file: _file,
      clock: _clock,
      turnId: turnId,
      generation: generation,
      admissionId: admissionId,
      tellsOldCalls: tellsOldCalls,
    );
    _stretches.touch(stretch);
  }

  /// A turn runs whose start was not seen: its events go on where the rows end.
  /// [turnId] is the one that its rows have. Other machines do not say it; there
  /// [startedAt], by the same clock as the times of the rows, and the [message]
  /// that it answers have to do, unless somebody knows that it [hasRows].
  void join({
    int? generation,
    String? turnId,
    DateTime? startedAt,
    String? message,
    String? admissionId,
    bool hasRows = false,
  }) {
    if (_live != null || isOver(generation)) return;
    final last = _stretches.last;
    _run(
      last != null &&
              (hasRows ||
                  _isOf(
                    last,
                    turnId: turnId,
                    startedAt: startedAt,
                    message: message,
                  ))
          ? last
          : message != null && !_stretches.hasTurn(message)
          ? _starts.unseen(message, turnId: turnId)
          : _starts.headless(turnId ?? '$generation', turnId: turnId),
      turnId: turnId,
      generation: generation,
      admissionId: admissionId,
    );
    if (startedAt != null) _live!.startedAt = startedAt;
  }

  /// Whether the turn that runs is the one that [last] belongs to.
  bool _isOf(
    Stretch last, {
    String? turnId,
    DateTime? startedAt,
    String? message,
  }) {
    if (last.isSummary) return false;
    if (turnId != null && last.turnId != null) return last.turnId == turnId;
    // What looks like its answer can be stored long before it ends. But the next
    // turn can begin in the same moment as the last one ended.
    final stored = last.rows.lastOrNull?.timestamp;
    final isOver = _stretches.isTurnOver(last);
    if (startedAt != null && stored != null) {
      if (stored.isAfter(startedAt)) return true;
      if (stored.isAtSameMomentAs(startedAt) && !isOver) return true;
    }
    if (message == null) return startedAt == null && last.endsWithTools;
    final first = _stretches.startOfTurn(last);
    return first.key == message ||
        first.head?.id == message ||
        // The message can be on an older page.
        first.isCutOff &&
            !isOver &&
            !last.isOver &&
            !_stretches.hasTurn(message) &&
            !_waiting.contains(message);
  }

  /// The next events tell a turn from its start, whatever is known of it. What
  /// the agent did in it is forgotten; its ids and the notes of the user stay.
  void restart() {
    _isRetold = true;
    final live = _live;
    if (live == null) return;
    _live = null;
    final from = _stretches.indexOf(_stretches.startOfTurn(live.stretch));
    if (from >= 0) _restarted = _emptyFrom(from);
  }

  /// Forgets what the agent did from the stretch at [from] on, and returns the
  /// one that is left.
  Stretch _emptyFrom(int from) {
    final turn = _stretches.from(from);
    _knownNotes.clear();
    for (var i = 1; i < turn.length; i++) {
      if (!turn[i - 1].goesOn) break;
      final place = turn[i - 1].names.place;
      _knownNotes.putIfAbsent(place, () => []).add(turn[i].emptied());
    }
    final first = turn.first.emptied();
    _stretches.replace(from, turn.length, [first]);
    return first;
  }

  /// How many calls had come to their end when the agent could read a note for
  /// the last time. After the last tools it still can.
  int get readCalls {
    final last = _live?.stretch ?? _stretches.last;
    return endedCalls - (last?.steps.lastOrNull?.endedCallCount ?? 0);
  }

  /// How many calls of tools in the last turn have come to their end.
  int get endedCalls {
    final last = _live?.stretch ?? _stretches.last;
    if (last == null) return 0;
    final first = _stretches.startOfTurn(last);
    return _stretches
        .from(_stretches.indexOf(first))
        .fold(0, (count, part) => count + part.endedCallCount);
  }

  /// Notes the user gave to the turn have their place here.
  bool _readNotes(LiveTurn live) {
    final before = live.stretch;
    _knownNotes.remove(live.stretch.names.place)?.forEach(_goOnIn);
    if (!_waiting.isEmpty) {
      _waiting
          .takeNotes(
            turn: live.admissionId,
            calls: endedCalls,
            joinsNotes: !isOwnGateway,
          )
          .map((note) => Stretch(note.id, head: note, at: _clock.now()))
          .forEach(_goOnIn);
    }
    return !identical(live.stretch, before);
  }

  void _goOnIn(Stretch note) {
    final live = _live!;
    live.stretch.changedAt = _followedAt = countUp();
    note
      ..turn = live.stretch.turn
      ..turnId = live.stretch.turnId
      ..names = (StepNames.after(live.stretch.names)..learn(note.names));
    _stretches.add(note);
    live.goOnIn(note);
  }

  // The end of a turn.

  bool complete(MessageCompleteEvent event, int? generation) {
    final live = _live;
    final admission = event.admissionId;
    // A message that left the line without a turn has no number.
    final isOfLine =
        generation == null &&
        event.outcome == 'cancelled' &&
        admission != null &&
        live?.admissionId != admission;
    if (isOfLine) {
      _waiting.removeAdmission(admission);
      return true;
    }
    if (live == null || isOver(generation)) return false;
    if (_wasShown(live, event)) return true;
    _returnToReply(live, event);
    live.complete(
      event,
      storesStop: !isOwnGateway || event.assistantRowId != null,
    );
    if (event.userRowId case final row?) {
      _nameRow(_stretches.startOfTurn(live.stretch), row, event.submissionId);
    }
    _end(live, at: countUp());
    final ended = live.stretch;
    if (ended.isSilent && ended.isBlank) {
      _stretches.replace(_stretches.indexOf(ended), 1, const []);
    }
    return true;
  }

  /// Notes that were given behind the last word of the agent wait there without
  /// an answer, so the turn ends in the stretch that said it.
  void _returnToReply(LiveTurn live, MessageCompleteEvent event) {
    final last = _stretches.indexOf(live.stretch);
    var index = last;
    while (index > 0 && _stretches[index].isUnanswered) {
      index--;
    }
    if (index < 0 || index == last) return;
    final before = _stretches[index];
    final said = before.steps.lastOrNull?.text?.text;
    if (!before.goesOn || said == null || said != event.text.trim()) return;
    for (final note in _stretches.from(index + 1)) {
      note
        ..isRunning = false
        ..goesOn = false
        ..isOver = true
        ..changedAt = countUp()
        ..touch();
    }
    before.goesOn = false;
    live.moveTo(before);
  }

  /// The rows had the whole turn already when its events were joined, so the
  /// stretch that waited for more is one too many.
  bool _wasShown(LiveTurn live, MessageCompleteEvent event) {
    final row = event.assistantRowId ?? event.userRowId;
    final extra = live.stretch;
    if (row == null) return false;
    // Notes that nobody read any more are stored behind the reply.
    if (extra.isUnanswered && event.assistantRowId != null) {
      final place = _stretches.placeOf(row);
      if (place == null) return false;
      live.vanished();
      extra.isOver = true;
      _end(live, at: countUp());
      return true;
    }
    if (extra.head != null || extra.rows.isNotEmpty) return false;
    // Tools that the rows had were found there.
    if (extra.steps.any((step) => step.uses.isNotEmpty)) return false;
    final place = _stretches.placeOf(row);
    if (place == null || identical(_stretches[place.$1], extra)) return false;
    final index = _stretches.indexOf(extra);
    // It can also go on with something that was said long before.
    if (event.assistantRowId == null &&
        _stretches.startOfTurn(_stretches[index - 1]) != _stretches[place.$1]) {
      return false;
    }
    _end(live, at: countUp());
    _stretches.replace(index, 1, const []);
    return true;
  }

  /// The row of the message the turn in [stretch] began with is known now.
  void _nameRow(Stretch stretch, int row, String? submissionId) {
    if (!stretch.isTurnStart) return;
    final head = stretch.head;
    // The machine can go on with an older message behind this one. Rows that say
    // their turn find it without that.
    if (head == null && stretch.turnId != null) return;
    final first = stretch.firstRow;
    if (first != null && first != row) return;
    final end = _stretches.lastRowBefore(stretch);
    if (end != null && row < end) return;
    final place = _stretches.placeOf(row);
    if (place != null && _stretches[place.$1] != stretch) return;
    if (head is UserMessage) {
      stretch.head = head.withRow(row);
      _stretches.touch(stretch);
    }
    if (submissionId == null || _keys.nameOf(submissionId) != stretch.key) {
      _keys.setStretch(row, stretch.key);
      if (head != null) _keys.setMessage(row, head.id);
    }
  }

  void _end(LiveTurn live, {required int at}) {
    _live = null;
    _knownNotes.clear();
    _endedGeneration = live.generation ?? _endedGeneration;
    _endedAt = at;
    final first = _stretches.indexOf(_stretches.startOfTurn(live.stretch));
    final last = _stretches.indexOf(live.stretch);
    for (var i = first; i >= 0 && i <= last; i++) {
      _stretches[i].changedAt = at;
    }
  }

  /// The machine does not run it any more, and its end was missed. Rows that
  /// were asked for since the last event know it. Returns whether anything ran.
  bool stop() {
    final live = _live;
    if (live == null) return false;
    live.vanished();
    _end(live, at: _followedAt);
    return true;
  }

  /// It lacks something that the rows have, so its [parts] are taken from them.
  void giveUp(Iterable<Stretch> parts) {
    _live = null;
    for (final stretch in parts) {
      stretch
        ..isRunning = false
        ..changedAt = null;
    }
  }
}
