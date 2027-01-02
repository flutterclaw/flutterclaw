import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../api/asks.dart';
import '../api/timeline.dart';
import '../ports/outbox.dart';
import 'ask_places.dart';
import 'item_list.dart';
import 'key_book.dart';
import 'message_texts.dart';
import 'page_merger.dart';
import 'row_facts.dart';
import 'step_changes.dart';
import 'stretch.dart';
import 'stretch_list.dart';
import 'tool_facts.dart';
import 'tool_outputs.dart';
import 'turn_tracker.dart';
import 'waiting_messages.dart';

/// Makes the items of a chat from what the machine stores and from what it says
/// while it works.
///
/// Rows and events describe the same things. Whichever comes first makes an
/// item, and the other one completes it. Nothing here waits or asks: the owner
/// brings what it got, and reads [items] when a method says that they changed.
final class TimelineBook {
  TimelineBook({
    required FileMaker file,
    this._clock = const SystemClock(),
    KeyBook? keys,
  }) : keys = keys ?? KeyBook() {
    waiting = WaitingMessages(keys: this.keys, file: file);
    outputs = ToolOutputs(stretches, file);
    _tracker = TurnTracker(
      stretches: stretches,
      waiting: waiting,
      keys: this.keys,
      file: file,
      clock: _clock,
    );
    _pages = PageMerger(
      stretches: stretches,
      tracker: _tracker,
      waiting: waiting,
      keys: this.keys,
      file: file,
    );
  }

  final Clock _clock;

  /// Remembers ids that do not follow from the rows.
  final KeyBook keys;

  /// The turns with their messages and rows.
  final StretchList stretches = StretchList();

  /// Messages that no turn has begun with.
  late final WaitingMessages waiting;
  late final AskPlaces asks = AskPlaces(stretches);
  late final ToolOutputs outputs;
  late final TurnTracker _tracker;
  late final PageMerger _pages;
  int _notices = 0;
  List<HermesAdmission> _pending = const [];
  bool _isHeld = false;

  /// Messages in their place in the chat that are in the line all the same.
  Set<String> _cutOff = const {};

  /// All items as they are now.
  ItemList get items => stretches.itemsWith(waiting.items);

  /// The message with [id], wherever it is.
  UserMessage? messageOf(String id) =>
      stretches.messageOf(id) ??
      waiting.items.where((item) => item.id == id).firstOrNull;

  // Rows.

  /// Take this before asking the machine for rows, and give it back with them.
  int get mark => _tracker.mark;

  /// Whether [rows] continue what is here, so that nothing is missing between
  /// them and what stays. [pending] is the line of the machine at that time, if
  /// it is not the last one that [setPending] got. The turn that runs here can
  /// be one that [isOver] by then.
  bool reaches(
    List<HermesMessage> rows, {
    List<HermesAdmission>? pending,
    bool isOver = false,
  }) =>
      _pages.reaches(rows, isOver: isOver) &&
      // Without any row, only what was said shows how far back that was.
      (stretches.firstRow != null ||
          waiting.areIn(rows, pending: pending ?? _pending));

  /// Somebody took the end of the chat away. What is here of it stays until the
  /// next rows come.
  void wasRewound() {
    _pages.wasRewound();
    _rewoundAt = _tracker.countUp();
  }

  int _rewoundAt = 0;

  /// Whether that happened after [mark], so that rows that were read since then
  /// can be from before and after it.
  bool wasRewoundAfter(int mark) => _rewoundAt > mark;

  /// Shows [rows], the end of the transcript as the machine had it at [asOf].
  /// What is here from their first row on is replaced, and what is older stays,
  /// unless they do not touch: then only [rows] remain.
  ///
  /// [isStart] says that nothing is before them, [isRunning] that the machine
  /// works.
  void showEnd(
    List<HermesMessage> rows, {
    required bool isStart,
    required int asOf,
    bool isRunning = false,
  }) {
    _pages.showEnd(rows, isStart: isStart, asOf: asOf);
    waiting.reconcile(
      _isShown,
      mark: asOf,
      calls: _tracker.readCalls,
      isRunning: isRunning || this.isRunning,
      turn: _working?.id ?? _tracker.live?.admissionId,
      endedAt: _tracker.endedAt,
    );
    if (_pending.isNotEmpty) _placePending();
  }

  /// Whether the message [id] has its place in the chat, so that the machine
  /// must have got it.
  bool isPlaced(String id) => _isShown(keys.nameOf(id));

  bool _isShown(String id) => stretches.newestFirst.any(
    (stretch) =>
        stretch.head?.id == id ||
        (stretch.rows.firstOrNull?.submissionIds.any(
              (name) => keys.nameOf(name) == id,
            ) ??
            false),
  );

  /// The part of [rows] that comes before everything that is here. It is empty
  /// when they are all known, and [showOlder] takes it when they touch.
  List<HermesMessage> unseenBefore(List<HermesMessage> rows) =>
      _pages.unseenBefore(rows);

  /// Adds [rows], which come right before those that are here.
  void showOlder(List<HermesMessage> rows, {required bool isStart}) {
    final calls = _tracker.endedCalls;
    _pages.showOlder(rows, isStart: isStart);
    waiting
      ..dropShown(_isShown)
      ..addCalls(_tracker.endedCalls - calls);
    if (_pending.isNotEmpty) _placePending();
  }

  /// Rows at the end of the chat that can be shown again without the machine:
  /// at most [limit], and whole turns if possible.
  List<HermesMessage> lastRows(int limit) => _pages.lastRows(limit);

  // The turn that runs.

  bool get isRunning => _tracker.live != null;

  /// The turn that runs, as the machine numbers them.
  int? get liveGeneration => _tracker.live?.generation;

  /// Applies an event. Returns whether [items] changed; what is written into a
  /// text that is on the screen already does not count.
  bool apply(HermesEvent event, {int? generation, String? admissionId}) {
    switch (event) {
      case final MessageStartEvent start:
        return _tracker.begin(start, generation, admissionId);
      case final MessageCompleteEvent end:
        return _tracker.complete(end, generation);
      case TodoUpdatedEvent(:final todos):
        return stretches.setTodos([
          for (final todo in todos)
            TodoEntry(text: todo.content, state: todoStateOf(todo.status)),
        ], changedIn: _tracker.live?.stretch);
      default:
        final hasChanged = _tracker.apply(event, generation);
        if (hasChanged && _tracker.live?.stretch.latestTodos != null) {
          stretches.placeTodos();
        }
        return hasChanged;
    }
  }

  /// The turn that runs waits for what [line] says, or for nothing. Returns
  /// whether [items] changed.
  bool joinWait(String line) => _tracker.live?.joinWait(line) ?? false;

  /// Whether the last turn is here from its beginning. It cannot be joined
  /// otherwise, because its events count what came before them.
  bool get hasTurnStart {
    final last = stretches.last;
    return last == null || stretches.startOfTurn(last).isTurnStart;
  }

  /// Whether the last turn that is here has the row [prompt], with which it
  /// began. Such a row alone shows nothing.
  bool endsWithTurnOf(int prompt) {
    final last = stretches.last;
    if (last == null || last.isSummary) return false;
    return stretches.startOfTurn(last).rows.any((row) => row.rowId == prompt);
  }

  /// A turn runs whose start was not seen: its events go on where the rows end.
  /// The rows of the turn have the [turnId], if the machine says that, and
  /// [startedAt] is by its clock, like the times of the rows. It [hasRows] when
  /// it is known that they end with it.
  void joinRunning({
    int? generation,
    String? turnId,
    DateTime? startedAt,
    bool hasRows = false,
  }) => _tracker.join(
    generation: generation,
    turnId: turnId,
    startedAt: startedAt,
    hasRows: hasRows,
    message: _answeredBy(generation),
    admissionId: _workingOn(generation)?.id,
  );

  /// What the machine works on, as far as `pending` says that. It can be older
  /// than the last events, so its turn can be over.
  HermesAdmission? get _working => _pending
      .where(
        (admission) =>
            admission.status == AdmissionStatus.started &&
            !admission.isSteering &&
            !_tracker.isOver(admission.executionGeneration),
      )
      .firstOrNull;

  /// The same, unless it is known to be about another turn than the one with the
  /// number [generation].
  HermesAdmission? _workingOn(int? generation) {
    final working = _working;
    final own = working?.executionGeneration;
    final isOther = own != null && generation != null && own != generation;
    return isOther ? null : working;
  }

  /// The message that the turn with the number [generation] answers.
  String? _answeredBy(int? generation) =>
      switch (_workingOn(generation)?.submissionId) {
        null => null,
        final started => keys.nameOf(started),
      };

  /// Whether others had their say since the machine began with what [start]
  /// tells of from its first step. When the turn began at [startedAt], everything
  /// that was done before is not its work, and neither is anything that is here
  /// when the machine was started again before it could do something.
  bool isOvertaken(MessageStartEvent start, {DateTime? startedAt}) {
    final sent = start.submissionId;
    if (sent == null) return false;
    final parts = stretches.turnOf(keys.nameOf(sent)).toList();
    if (parts.isEmpty) return false;
    if (!identical(parts.last, stretches.last)) return true;
    final hasBegun = waiting.hasBegun(sent);
    if (startedAt == null && !hasBegun) return false;
    return parts.any(
      (part) => part.rows.any(
        (row) =>
            row.part.isWork &&
            (hasBegun || (row.timestamp?.isBefore(startedAt!) ?? false)),
      ),
    );
  }

  /// The next events tell a turn from its start, whatever is known of it. What
  /// the agent did in it is forgotten; its ids and the notes of the user stay.
  void restartTurn() => _tracker.restart();

  /// The model was asked since the turn began, but no event is going to say so.
  void wasAsked() => _tracker.live?.missedEvents();

  /// What the rows have of the turn that runs. Nobody can tell from them where
  /// a turn begins that no message started, unless the one before was over. It
  /// [isHidden] when its events say so, and then it began with the last prompt.
  /// What became of calls that were lost is stored right before that.
  List<HermesMessage> storedPart({bool isHidden = false}) {
    final live = _tracker.live;
    if (live == null) return const [];
    final first = stretches.startOfTurn(live.stretch);
    final message = _answeredBy(live.generation);
    final rows = [
      // The machine went on with it after others had their say.
      if (message != null && first.key != message && first.head?.id != message)
        for (final stretch in stretches.turnOf(message)) ...stretch.rows,
      for (final stretch in stretches.from(stretches.indexOf(first)))
        ...stretch.rows,
    ];
    if (!isHidden) return rows;
    final prompt = rows.lastIndexWhere(
      (row) => row.part == RowRole.hiddenPrompt || row.part == RowRole.wakeUp,
    );
    var start = max(prompt, 0);
    while (start > 0 && rows[start - 1].part == RowRole.toolResult) {
      start--;
    }
    return rows.sublist(start);
  }

  /// The last turn ended while its rows were on their way. They can lack what
  /// was stored behind its answer, so the next ones have to reach back to it.
  void doubtEnd() => stretches.last?.changedAt = _tracker.countUp();

  /// Events were missed. The next rows decide whether the turn that runs can go
  /// on as it is; if they know more, it has to be joined again. It has to be in
  /// any case when its events are going to come [again].
  void loseTrack({bool again = false}) {
    _tracker.live?.missedEvents();
    _pages.isUncertain = isRunning;
    _pages.isLost = isRunning && again;
  }

  /// The machine says that nothing runs. Returns whether something did here.
  bool stopRunning() => _tracker.stop();

  // What the machine asks and remarks.

  /// Shows [ask], or changes its [state]. Returns whether anything changed.
  bool showAsk(Ask ask, {AskState? state}) {
    final live = _tracker.live;
    final changed = asks.show(
      ask,
      state: state,
      at: ask.askedAt ?? _clock.now(),
      where: _placeForMore,
    );
    if (changed == null) return false;
    if (live != null && identical(live.stretch, changed)) {
      final waits = changed.asks.any((item) => item.state is AskOpen);
      live.pauseFor(waits ? const WorkPause(WorkPauseReason.user) : null);
    }
    return true;
  }

  /// Where something goes that is no part of the conversation.
  Stretch _placeForMore() {
    final last = _tracker.live?.stretch ?? stretches.last;
    if (last != null) return last;
    final now = _clock.now();
    final first = Stretch('note:${now.microsecondsSinceEpoch}', at: now);
    stretches.add(first);
    return first;
  }

  /// Adds a line that nobody said and that the machine does not store.
  void addNotice(NoticeKind kind, String text) {
    final now = _clock.now();
    final stretch = _placeForMore();
    final count = ++_notices;
    (stretch.isRunning ? stretch.notices : stretch.laterNotices).add(
      ChatNotice(
        id: '${stretch.key}:note:${now.microsecondsSinceEpoch}:$count',
        at: now,
        kind: kind,
        text: text,
      ),
    );
    stretch.changedAt = _tracker.countUp();
    stretches.touch(stretch);
  }

  /// Takes the to-do list as the machine has it.
  bool setTodos(List<JsonMap> rows) => stretches.setTodos(todosOf(rows));

  /// Takes over the line of the machine, as `pending` lists it.
  void setPending(List<HermesAdmission> pending, {required bool isHeld}) {
    _pending = pending;
    _isHeld = isHeld;
    _placePending();
  }

  /// The admission of the message [id] while the machine keeps it in its line,
  /// or waits for the user to say what becomes of it.
  HermesAdmission? admissionOf(String id) => _pending
      .where((admission) => WaitingMessages.nameOf(admission, keys) == id)
      .firstOrNull;

  void _placePending() {
    final states = <String, SendState>{};
    final line = <HermesAdmission>[];
    for (final admission in _pending) {
      final id = WaitingMessages.nameOf(admission, keys);
      if (stretches.messageOf(id) == null) {
        line.add(admission);
        continue;
      }
      // Its turn was cut off.
      if (admission.status == AdmissionStatus.unknown) waiting.setBegun(id);
      states[id] = switch (admission.status) {
        AdmissionStatus.unknown => const Uncertain(),
        AdmissionStatus.queued when _isHeld || isRunning => Queued(
          isHeld: _isHeld,
        ),
        _ => const Sent(),
      };
    }
    waiting.setPending(
      line,
      mark: mark,
      isHeld: _isHeld,
      isIdle: !isRunning && _working == null,
    );
    for (final id in {..._cutOff, ...states.keys}) {
      final state = states[id] ?? const Sent();
      stretches.changeMessage(id, (message) => message.withSend(state));
    }
    _cutOff = {...states.keys};
  }

  /// Takes over what this phone is sending. The [withdrawn] messages do not go
  /// to the agent when they are not in it any more.
  void setOutgoing(
    List<Outgoing> outgoing, {
    Set<String> withdrawn = const {},
  }) {
    waiting.setOutgoing(
      [
        for (final own in outgoing)
          if (!isPlaced(own.id)) own,
      ],
      mark: mark,
      lastRow: stretches.lastRow,
      withdrawn: withdrawn,
    );
    // Rows that are asked for from now on know what the machine has taken.
    _tracker.countUp();
  }

  /// The machine gave the message [id] to the turn with the number
  /// [generation], or to the one that runs. It stores the message under the name
  /// [storedAs], if that is another one. [isBehind] says that events wait to be
  /// applied, so that the turn is further than here. Then this has to be called
  /// again behind them.
  void markSteering(
    String id, {
    int? generation,
    String? storedAs,
    bool isBehind = false,
  }) {
    if (storedAs != null) keys.setName(storedAs, id);
    waiting.markSteering(
      id,
      mark: mark,
      calls: isBehind ? null : _tracker.endedCalls,
      turn: _turnOf(generation),
    );
  }

  /// The admission of the turn with the number [generation], as far as somebody
  /// said it.
  String? _turnOf(int? generation) {
    if (_tracker.isOver(generation)) return _pastTurn;
    final (live, working) = (_tracker.live, _working);
    if (generation == null) return working?.id ?? live?.admissionId;
    return working?.executionGeneration == generation
        ? working!.id
        : live?.generation == generation
        ? live!.admissionId
        : null;
  }

  /// Stands for a turn that ended before its number could be looked up.
  static const String _pastTurn = '';

  /// Whether the machine is the gateway of this app, which stores some things
  /// in another way than Hermes does.
  bool get isOwnGateway => _tracker.isOwnGateway;
  set isOwnGateway(bool value) => _tracker.isOwnGateway = value;
}
