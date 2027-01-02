import 'package:collection/collection.dart';
import 'package:fc_hermes/fc_hermes.dart' show HermesMessage;

import '../api/files.dart';
import '../api/timeline.dart';
import 'failure_facts.dart';
import 'same_item.dart';
import 'step.dart';
import 'step_changes.dart';
import 'step_names.dart';
import 'tool_facts.dart';

export 'step.dart';

/// A part of a chat that starts with something the user said, or with nothing
/// at all, and holds everything until the next thing the user said: one item
/// of work, what was asked, and one reply.
///
/// It is filled from rows of the machine, from events, or from both.
final class Stretch {
  Stretch(this.key, {this.head, this.at, String? turn, StepNames? names})
    : turn = turn ?? key,
      names = names ?? StepNames(key);

  /// Tells it apart from all others in the chat.
  final String key;

  /// The key of the first stretch of the turn, as it was known when this one
  /// was shown for the first time.
  String turn;

  /// The id that the machine gave the turn, if its rows say that.
  String? turnId;

  /// What it starts with. Null when that is hidden or not loaded yet.
  TimelineItem? head;

  /// It only says that older messages were summarized. That can happen in the
  /// middle of a turn, but no turn goes on in it.
  bool get isSummary => switch (head) {
    ChatNotice(:final kind) => kind == NoticeKind.compacted,
    _ => false,
  };

  /// It goes on with a turn, after something the user said to that.
  bool get isNote => switch (head) {
    UserMessage(:final wasSteering) => wasSteering,
    _ => false,
  };

  /// It is a note, and nothing has happened since. Perhaps the turn was over
  /// before anybody read it.
  bool get isUnanswered => isNote && steps.isEmpty && failure == null;

  /// Whether its first row says how everything in it is named, whatever is
  /// before that. An event can have told the head before its row was loaded.
  bool get isNamed => head != null && !isNote && !isCutOff;

  /// Whether a turn can begin with it. When it is the first of a turn and does
  /// not, the beginning is on an older page.
  bool get isTurnStart => !isCutOff && !isNote;

  /// The rows say that the machine goes on with something older here, after
  /// others had their say.
  bool get isResumed =>
      turnId != null && rows.isNotEmpty && head == null && !isCutOff;

  /// When it began, for the time the work took.
  DateTime? at;

  final List<Step> steps = [];

  /// Where each use of a tool is, by the id of its call. When a model uses an
  /// id again, it is the last one.
  final Map<String, (Step, int)> calls = {};

  /// Calls of which only the result is here. They were made in another stretch,
  /// or before the first row that is loaded.
  final Set<String> strays = {};

  /// Gives the steps their ids.
  StepNames names;

  /// Adds a step.
  Step addStep() {
    final step = Step(names.addStep());
    steps.add(step);
    return step;
  }

  /// Adds the [use] of a tool to [step].
  void addUse(String callId, Step step, ToolStep use) {
    names.addCall(callId, use.id);
    calls[callId] = (step, step.uses.length);
    step.uses.add(use);
  }

  /// Adds the [use] of a tool that was not called here. It says nothing about
  /// where the turn is, so no name depends on it.
  void addStray(String callId, ToolStep use) {
    final step = Step(use.id)..uses.add(use);
    strays.add(callId);
    calls[callId] = (step, 0);
    steps.add(step);
  }

  /// Moves the result of the call [callId] from [other] to the call.
  void takeResult(String callId, Stretch other) {
    final (step, index) = calls[callId]!;
    final (otherStep, otherIndex) = other.calls.remove(callId)!;
    other.strays.remove(callId);
    final use = step.uses[index] as ToolStep;
    final result = otherStep.uses.removeAt(otherIndex) as ToolStep;
    step.uses[index] = use.withResultOf(result);
    other.rowSteps.removeWhere((_, id) => id == result.id);
    other.calls.updateAll(
      (_, place) => identical(place.$1, otherStep) && place.$2 > otherIndex
          ? (otherStep, place.$2 - 1)
          : place,
    );
    if (otherStep.isEmpty) other.steps.remove(otherStep);
  }

  /// The step or the use of a tool that is added next had [id] before.
  void resume(String id) {
    if (steps.lastOrNull?.isEmpty ?? false) steps.removeLast();
    names.resume(id);
  }

  /// Tools the model is still writing calls for, in order.
  final List<String> drafts = [];

  /// Whether the next thing that comes belongs to another call of the model.
  bool isAtBoundary = false;
  final List<AskItem> asks = [];

  /// Remarks of the machine that came up in it.
  final List<ChatNotice> notices = [];

  /// Remarks that came when it was over.
  final List<ChatNotice> laterNotices = [];

  /// The to-do list as it was changed in here for the last time.
  List<TodoEntry>? latestTodos;

  /// Set in the last stretch that changed the list, where it is shown.
  TodoList? todos;
  ChatFailure? failure;

  /// Whether the turn had used tools before it.
  bool followsUses = false;

  /// Whether the turn has used tools by its end, so it must not be sent again.
  bool get hadUses => followsUses || steps.any((step) => step.uses.isNotEmpty);

  /// The page that came now shows that the turn had used tools before.
  void followUses() {
    followsUses = true;
    if (failure case final known?) failure = afterEffects(known);
  }

  /// The agent works on it now.
  bool isRunning = false;

  /// The turn went on after it, so nothing in it is the reply.
  bool goesOn = false;

  /// Whether the turn goes on in [next], which is not so when that is a note
  /// behind the end.
  bool goesOnIn(Stretch next) =>
      next.isNote &&
      !isRunning &&
      (!hasEnding || endsWithTools || !next.isUnanswered);

  /// The machine said that the turn ended here. When it was stopped before it
  /// said anything, nothing else shows that.
  bool isOver = false;

  /// The agent did something here and chose not to say anything about it.
  bool isSilent = false;
  WorkPause? pause;
  Duration? duration;

  /// Rows it was made from, from old to new.
  final List<HermesMessage> rows = [];

  /// The number of its first row, as far as it is known.
  int? get firstRow =>
      rows.firstOrNull?.rowId ??
      switch (head) {
        UserMessage(:final rowId) => rowId,
        _ => null,
      };

  /// The number of its last row, as far as it is known. That of a summary says
  /// when it was made, and nothing about its place.
  int? get lastRow {
    if (isSummary) return null;
    final stored = rows.lastOrNull?.rowId;
    final reply = steps.lastOrNull?.text?.rowId;
    if (stored == null || reply == null) return stored ?? reply ?? firstRow;
    return stored > reply ? stored : reply;
  }

  /// The id of the step or of the use of a tool that each row brought.
  final Map<int, String> rowSteps = {};

  /// Its beginning is not loaded: an older page may complete it.
  bool isCutOff = false;

  List<TimelineItem> _items = const [];
  bool _isDirty = true;

  /// Call this after every change.
  void touch() => _isDirty = true;

  /// Starts from the items of [other], which this one replaces on the screen.
  void takeItemsOf(Stretch other) {
    _items = other._items;
    _isDirty = true;
  }

  /// The same stretch without what the agent did in it.
  Stretch emptied() =>
      Stretch(
          key,
          head: head,
          at: at,
          turn: turn,
          names: StepNames.again(names, first: steps.firstOrNull?.id),
        )
        ..takeItemsOf(this)
        ..rows.addAll(rows)
        ..rowSteps.addAll(rowSteps)
        ..asks.addAll(asks)
        ..notices.addAll(notices)
        ..laterNotices.addAll(laterNotices)
        ..turnId = turnId
        ..isCutOff = isCutOff;

  /// Whether it was seen to happen after its last rows were stored.
  bool get isWatched => isRunning || changedAt != null;

  bool hasStepOf(Stretch other) {
    final ids = {for (final step in other.steps) step.id};
    return steps.any((step) => ids.contains(step.id));
  }

  /// Counts up; when it was changed by events for the last time. Null while it
  /// is only known from rows.
  int? changedAt;

  String get workId => '$key:work';

  // What the user says in between can be missing at first, so these do not
  // depend on it.
  String get replyId => '$turn:reply';
  String get failureId => '$turn:failure';

  /// The step whose text is the reply, unless the turn goes on without it.
  Step? get replyStep {
    if (goesOn) return null;
    final isOver = !isRunning && failure == null;
    for (final step in steps.reversed) {
      final text = step.text;
      if (step.uses.isNotEmpty) {
        if (!isOver || !step.uses.every(_isChore)) return null;
        if (text != null) return step;
      } else if (text != null) {
        return text.isInterim ? null : step;
      }
      // Behind it there can still be a thought that led to nothing.
    }
    return null;
  }

  /// Whether [use] is over and was none that an answer waits for.
  static bool _isChore(WorkEntry use) =>
      use is ToolStep &&
      isChore(use.tool) &&
      (use.state == StepState.done ||
          use.state == StepState.failed ||
          use.output != null);

  /// The last thing in it are tools. The turn can go on after them, even when
  /// it looks as if it was over.
  bool get endsWithTools =>
      failure == null && (steps.lastOrNull?.uses.isNotEmpty ?? false);

  /// The last text before the one of [reply] when both say the same. Machines
  /// write the reply again when tools were used after it, and it is not told
  /// whether the model repeated itself. Once is enough either way.
  Step? _saidBefore(Step reply) {
    final said = reply.text!;
    if (said.live != null) return null;
    final between = steps.sublist(0, steps.lastIndexOf(reply));
    final place = between.lastIndexWhere((step) => step.text != null);
    if (place < 0) return null;
    final before = between[place];
    final text = before.text!;
    // Its end was missed when no row has it and nobody told it as a whole. The
    // same beginning says little, unless the tools between only tidied up.
    final isPart =
        text.rowId == null &&
        !text.isInterim &&
        between
            .skip(place)
            .expand((step) => step.uses)
            .every((use) => use is ToolStep && isChore(use.tool));
    final isSame = isPart
        ? said.text.startsWith(text.text)
        : said.text == text.text;
    return isSame ? before : null;
  }

  /// Nothing is known of it yet.
  bool get isBlank => rows.isEmpty && isEmpty;

  /// There is nothing to see of it.
  bool get isEmpty =>
      head == null &&
      steps.isEmpty &&
      asks.isEmpty &&
      notices.isEmpty &&
      laterNotices.isEmpty &&
      failure == null;

  /// It has nothing of the conversation.
  bool get isOnlyRemarks =>
      !isRunning &&
      head == null &&
      steps.isEmpty &&
      rows.isEmpty &&
      failure == null;

  /// Nothing more is missing in it.
  bool get isSettled =>
      !isRunning && (failure != null || replyStep?.text?.live == null);

  /// Whether it says anything at its end, so that what follows without a word
  /// of the user is something new.
  bool get hasEnding {
    if (failure != null || isSilent) return true;
    final reply = replyStep?.text;
    return reply != null &&
        (reply.end == ReplyEnd.complete || reply.end == ReplyEnd.stopped);
  }

  /// How many of the tools that were called in it have come to their end.
  int get endedCallCount =>
      steps.fold(0, (count, step) => count + step.endedCallCount);

  /// Whether everything that [stored] has is here as well.
  bool covers(Stretch? stored) {
    if (stored == null) return true;
    if (goesOn != stored.goesOn) return false;
    final known = {for (final step in steps) step.id: step};
    return stored.steps.every((step) {
      final here = known[step.id];
      return here != null &&
          (step.text == null || here.text != null) &&
          step.uses.every((use) => here.uses.any((own) => _knows(own, use)));
    });
  }

  static bool _knows(WorkEntry own, WorkEntry stored) {
    if (own.id != stored.id) return false;
    if (own is! ToolStep || stored is! ToolStep) return true;
    return own.state != StepState.preparing &&
        (own.state != StepState.running || stored.state == StepState.running);
  }

  /// The items as the app shows them. Items that did not change are the same
  /// objects as the last time.
  List<TimelineItem> get items {
    if (!_isDirty) return _items;
    _isDirty = false;
    final before = {for (final item in _items) item.id: item};
    TimelineItem keep(TimelineItem item) => keepItem(before[item.id], item);

    final reply = replyStep;
    final repeated = reply == null ? null : _saidBefore(reply);
    final files = <ChatFile>[];
    final entries = <WorkEntry>[];
    for (final step in steps) {
      if (step.thought case final thought?) entries.add(thought);
      final isInterim = !identical(step, reply) && !identical(step, repeated);
      if (step.text case final text? when isInterim) {
        files.addAll(text.files);
        if (text.text.isNotEmpty) {
          entries.add(Interim(id: step.textId, text: text.text));
        }
      }
      entries.addAll(step.uses);
    }
    final work = _work(entries, before[workId], isWriting: reply != null);
    _items = [
      ?head,
      if (work != null) keep(work),
      ...asks,
      ...notices,
      ?todos,
      if (reply?.text case final text?) keep(_reply(text, files)),
      ?failure,
      ...laterNotices,
    ];
    return _items;
  }

  Work? _work(
    List<WorkEntry> entries,
    TimelineItem? before, {
    required bool isWriting,
  }) {
    if (entries.isEmpty && pause == null) return null;
    final known = before is Work
        ? {for (final entry in before.entries) entry.id: entry}
        : const <String, WorkEntry>{};
    return Work(
      id: workId,
      at: before?.at ?? at,
      entries: List.unmodifiable([
        for (final entry in entries) keepEntry(known[entry.id], entry),
      ]),
      isRunning: isRunning && !isWriting,
      duration: isRunning ? null : duration,
      waitsFor: isRunning ? pause : null,
    );
  }

  /// [files] came with the texts before it.
  AgentReply _reply(StepText text, List<ChatFile> files) => AgentReply(
    id: replyId,
    at: text.at,
    text: text.text,
    live: text.live,
    files: [...files, ...text.files],
    end: text.end,
    model: text.model,
    standsInFor: text.standsInFor,
    effort: text.effort,
    footer: text.footer,
    delivery: text.delivery,
    pictures: text.pictures,
    rowId: text.rowId,
  );
}
