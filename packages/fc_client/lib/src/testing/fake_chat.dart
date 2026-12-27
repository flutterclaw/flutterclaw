import 'dart:async';

import '../api/agents.dart';
import '../api/asks.dart';
import '../api/chat.dart';
import '../api/chat_handle.dart';
import '../api/files.dart';
import '../api/live.dart';
import '../api/live_text.dart';
import '../api/models.dart';
import '../api/plain_line.dart';
import '../api/timeline.dart';
import '../api/trouble.dart';
import 'beats.dart';
import 'fake_machine.dart';

/// A chat that plays scripts. Tests change it from the side of the machine with
/// [show], [play] and [update], and look at what the screen did.
final class FakeChat implements ChatHandle {
  FakeChat({
    required this.machine,
    required AgentSummary agent,
    required ChatRef ref,
    String? title,
    List<TimelineItem> items = const [],
    ChatDetails Function(ChatDetails details)? details,
    this.origin = ChatOrigin.app,
    this.channel,
    this.lastActiveAt,
    this.isPinned = false,
    this.isUnread = false,
    this.isArchived = false,
  }) : _ref = ref,
       firstRef = ref,
       timeline = LiveValue(
         Timeline(items: items, state: TimelineState.current),
       ),
       details = LiveValue(
         (details ?? (d) => d)(
           ChatDetails(
             agent: agent,
             ref: ref.isUnborn ? null : ref,
             title: title,
             modelName: agent.model,
           ),
         ),
       );

  final FakeMachine machine;

  /// The one the chat was opened with, before the machine knew it.
  final ChatRef firstRef;
  ChatRef _ref;
  ChatRef get ref => _ref;
  final ChatOrigin origin;
  final String? channel;
  DateTime? lastActiveAt;
  bool isPinned;
  bool isUnread;
  bool isArchived;

  /// What the agent does after each message. The last script is used again.
  List<List<Beat>> scripts = [
    [const Answer('Done.')],
  ];

  /// Messages from the screen, and other things it asked for.
  final List<ChatMessage> sent = [];
  final List<String> calls = [];

  /// Thrown by the next call that can fail.
  Trouble? nextTrouble;

  /// Between two words of an answer.
  Duration pace = const Duration(milliseconds: 40);

  @override
  final LiveValue<Timeline> timeline;

  @override
  final LiveValue<ChatDetails> details;

  @override
  final LiveValue<ChatMessage> draft = LiveValue(const ChatMessage());

  @override
  final LiveValue<List<String>> suggestions = LiveValue(const []);

  /// What [loadOlder] brings, one page after the other.
  final List<List<TimelineItem>> older = [];

  /// Thrown by the next [loadOlder].
  Trouble? olderTrouble;

  /// What [takeBack], [edit], [regenerate], [answer], [commands] and [run] wait
  /// for before they arrive, as on a slow connection.
  Future<void>? delay;

  int _count = 0;
  int _turn = 0;
  bool _visible = false;
  final Map<String, Completer<bool>> _waiting = {};

  /// Changes with every turn, so that a stopped script notices.
  Object? _playing;

  bool get isVisible => _visible;

  @override
  set isVisible(bool value) {
    _visible = value;
    if (value) isUnread = false;
  }

  String _newId() => '${ref.chatId}-${++_count}';

  List<TimelineItem> get items => timeline.value.items;

  /// Replaces the timeline, for example with one that failed to load.
  void show(Timeline next) => timeline.value = next;

  void _setItems(List<TimelineItem> next) => timeline.value = Timeline(
    items: List.unmodifiable(next),
    hasOlder: timeline.value.hasOlder,
    isLoadingOlder: timeline.value.isLoadingOlder,
    state: timeline.value.state,
    trouble: timeline.value.trouble,
  );

  void add(TimelineItem item) => _setItems([...items, item]);

  /// Replaces the item with the id of [item], or adds it.
  void put(TimelineItem item) {
    final at = items.lastIndexWhere((other) => other.id == item.id);
    at < 0 ? add(item) : _setItems([...items]..[at] = item);
  }

  /// The machine hears of the chat.
  void beBorn(String chatId) {
    _ref = ChatRef(
      machineId: ref.machineId,
      agentId: ref.agentId,
      chatId: chatId,
    );
    update();
  }

  void update({
    String? title,
    String? modelId,
    String? modelName,
    String? effort,
    int? contextUsed,
    int? contextLimit,
    bool? isRunning,
    DateTime? runningSince,
    bool? isReadOnly,
  }) {
    final now = details.value;
    final running = isRunning ?? now.isRunning;
    details.value = ChatDetails(
      agent: now.agent,
      ref: ref.isUnborn ? null : ref,
      title: title ?? now.title,
      modelId: modelId ?? now.modelId,
      modelName: modelName ?? now.modelName,
      effort: effort ?? now.effort,
      contextUsed: contextUsed ?? now.contextUsed,
      contextLimit: contextLimit ?? now.contextLimit,
      isRunning: running,
      runningSince: running ? runningSince ?? now.runningSince : null,
      isReadOnly: isReadOnly ?? now.isReadOnly,
    );
    machine.chatChanged(this);
  }

  void _check(String call) {
    calls.add(call);
    final trouble = nextTrouble;
    nextTrouble = null;
    if (trouble != null) throw trouble;
  }

  // The agent.

  /// Plays a turn until its end, or until somebody stops it.
  Future<void> play(List<Beat> beats) async {
    final playing = _playing = Object();
    bool isOver() => _playing != playing;
    final workId = _newId();
    final startedAt = DateTime.now();
    final entries = <WorkEntry>[];
    void showWork({bool isRunning = true, WorkPause? waitsFor}) {
      if (entries.isEmpty && waitsFor == null) return;
      put(
        Work(
          id: workId,
          at: startedAt,
          entries: List.unmodifiable(entries),
          isRunning: isRunning,
          duration: isRunning ? null : DateTime.now().difference(startedAt),
          waitsFor: waitsFor,
        ),
      );
    }

    void setEntry(WorkEntry entry) {
      final at = entries.indexWhere((other) => other.id == entry.id);
      at < 0 ? entries.add(entry) : entries[at] = entry;
      showWork();
    }

    update(isRunning: true, runningSince: startedAt);
    for (final beat in beats) {
      if (isOver()) return;
      switch (beat) {
        case Wait(:final duration):
          await Future<void>.delayed(duration);
        case Think(:final text):
          final id = _newId();
          final live = LiveText();
          setEntry(Thought(id: id, live: live));
          final began = DateTime.now();
          await _write(live, text, isOver);
          if (isOver()) return;
          setEntry(
            Thought(
              id: id,
              text: text,
              duration: DateTime.now().difference(began),
            ),
          );
        case final UseTool use:
          final id = _newId();
          final began = DateTime.now();
          ToolStep step(StepState state) => ToolStep(
            id: id,
            tool: use.tool,
            arguments: use.arguments,
            target: use.target,
            label: use.label,
            state: state,
            startedAt: began,
            duration: state == StepState.running ? null : use.takes,
            summary: state == StepState.running ? null : use.summary,
            output: state == StepState.running ? null : use.output,
            diff: use.diff,
            files: state == StepState.running ? const [] : use.files,
            isParallel: use.isParallel,
          );
          setEntry(step(StepState.running));
          await Future<void>.delayed(use.takes);
          if (isOver()) return;
          setEntry(step(use.fails ? StepState.failed : StepState.done));
        case SayInBetween(:final text):
          setEntry(Interim(id: _newId(), text: text));
        case Answer(:final text, :final files):
          showWork(isRunning: false);
          final id = _newId();
          final live = LiveText();
          put(AgentReply(id: id, at: DateTime.now(), live: live));
          await _write(live, text, isOver);
          put(
            AgentReply(
              id: id,
              at: DateTime.now(),
              text: live.text,
              files: files,
              end: isOver() ? ReplyEnd.stopped : ReplyEnd.complete,
            ),
          );
        case AskUser(:final ask):
          showWork(waitsFor: const WorkPause(WorkPauseReason.user));
          final isYes = await _askUser(ask(_newId(), ref));
          if (isOver()) return;
          showWork();
          if (!isYes) {
            showWork(isRunning: false);
            put(
              AgentReply(id: _newId(), at: DateTime.now(), text: 'All right.'),
            );
            _end(playing);
            return;
          }
        case Break(:final failure):
          showWork(isRunning: false);
          put(failure);
      }
    }
    if (isOver()) return;
    showWork(isRunning: false);
    _end(playing);
  }

  void _end(Object playing) {
    if (_playing != playing) return;
    _playing = null;
    lastActiveAt = DateTime.now();
    if (!_visible) isUnread = true;
    update(isRunning: false);
  }

  Future<void> _write(
    LiveText live,
    String text,
    bool Function() isOver,
  ) async {
    for (final word in RegExp(r'\S+\s*|\s+').allMatches(text)) {
      if (isOver()) break;
      live.add(word[0]!);
      if (pace > Duration.zero) await Future<void>.delayed(pace);
    }
    live.finish();
  }

  /// Shows [ask] here and among the requests of the machine. Completes with
  /// whether the user agreed or answered.
  Future<bool> _askUser(Ask ask) {
    put(AskItem(id: ask.id, at: DateTime.now(), ask: ask));
    machine.addAsk(ask);
    return (_waiting[ask.id] = Completer()).future;
  }

  /// Settles a request, as if [by] had answered it if that is not null.
  void settle(
    Ask ask, {
    ApprovalChoice? choice,
    Map<String, List<String>>? answers,
    String? by,
    bool isExpired = false,
  }) {
    put(
      AskItem(
        id: ask.id,
        at: DateTime.now(),
        ask: ask,
        state: isExpired
            ? const AskOver()
            : AskAnswered(
                choice: choice,
                answers: answers,
                by: by,
                at: DateTime.now(),
              ),
      ),
    );
    machine.removeAsk(ask);
    _waiting
        .remove(ask.id)
        ?.complete(!isExpired && choice != ApprovalChoice.deny);
  }

  // The screen.

  @override
  void saveDraft(ChatMessage message) => draft.value = message;

  @override
  Future<void> loadOlder() async {
    if (olderTrouble case final trouble?) {
      olderTrouble = null;
      throw trouble;
    }
    if (older.isEmpty) return;
    final page = older.removeAt(0);
    timeline.value = Timeline(
      items: List.unmodifiable([...page, ...items]),
      hasOlder: older.isNotEmpty,
      state: timeline.value.state,
    );
  }

  @override
  void retry() => calls.add('retry');

  @override
  String send(ChatMessage message, {SendMode mode = SendMode.now}) {
    calls.add('send');
    sent.add(message);
    draft.value = const ChatMessage();
    final id = _newId();
    final isRunning = details.value.isRunning;
    final isUp = machine.link.value.isUp;
    if (isUp && ref.isUnborn) machine.bear(this);
    add(
      UserMessage(
        id: id,
        at: DateTime.now(),
        text: message.text,
        files: message.files,
        send: !isUp
            ? const WaitingForMachine()
            : isRunning && mode == SendMode.afterThis
            ? const Queued()
            : const Sent(),
        wasSteering: isUp && isRunning && mode == SendMode.now,
        canEdit: isUp && !isRunning,
      ),
    );
    lastActiveAt = DateTime.now();
    machine.chatChanged(this);
    if (isUp && !isRunning && scripts.isNotEmpty) {
      final script =
          scripts[_turn < scripts.length ? _turn : scripts.length - 1];
      _turn++;
      unawaited(play(script));
    }
    return id;
  }

  void _setSend(String itemId, SendState state) {
    for (final item in items) {
      if (item is UserMessage && item.id == itemId) {
        put(
          UserMessage(
            id: item.id,
            at: item.at,
            text: item.text,
            files: item.files,
            send: state,
          ),
        );
      }
    }
  }

  @override
  void resend(String itemId) {
    calls.add('resend $itemId');
    _setSend(itemId, const Sent());
  }

  @override
  Future<ChatMessage?> takeBack(String itemId) async {
    if (delay case final delay?) await delay;
    _check('takeBack $itemId');
    for (final item in items) {
      if (item is UserMessage && item.id == itemId) {
        _setItems([
          for (final other in items)
            if (other.id != itemId) other,
        ]);
        return ChatMessage(text: item.text, files: item.files);
      }
    }
    return null;
  }

  @override
  Future<void> sendNow(String itemId) async {
    _check('sendNow $itemId');
    _setSend(itemId, const Sent());
  }

  @override
  Future<void> stop() async {
    _check('stop');
    _playing = null;
    for (final item in items) {
      if (item is Work && item.isRunning) {
        put(
          Work(
            id: item.id,
            at: item.at,
            entries: item.entries,
            duration: DateTime.now().difference(item.at ?? DateTime.now()),
          ),
        );
      }
    }
    update(isRunning: false);
  }

  @override
  Future<void> goOn() async {
    _check('goOn');
    if (scripts.isNotEmpty) unawaited(play(scripts.last));
  }

  @override
  Future<void> edit(String itemId, ChatMessage message) async {
    await _sayAgain(message);
    _check('edit $itemId');
    final at = items.indexWhere((item) => item.id == itemId);
    if (at >= 0) _setItems(items.sublist(0, at));
    send(message);
  }

  /// The machine forgets the old words before it has the new ones. Until then
  /// they are the draft, unless there is one.
  Future<void> _sayAgain(ChatMessage message) async {
    final before = draft.value;
    if (before.isEmpty) draft.value = message;
    if (delay case final delay?) await delay;
    if (before.isEmpty) draft.value = before;
  }

  @override
  Future<void> regenerate() async {
    if (items.whereType<UserMessage>().lastOrNull case final last?) {
      await _sayAgain(ChatMessage(text: last.text, files: last.files));
    }
    _check('regenerate');
    final at = items.lastIndexWhere((item) => item is UserMessage);
    if (at >= 0) _setItems(items.sublist(0, at + 1));
    if (scripts.isNotEmpty) unawaited(play(scripts.last));
  }

  @override
  Future<ChatRef> branch(String itemId) async {
    _check('branch $itemId');
    final at = items.indexWhere((item) => item.id == itemId);
    return machine
        .addChat(
          agentId: ref.agentId,
          title: details.value.title,
          items: items.sublist(0, at + 1),
        )
        .ref;
  }

  @override
  Future<AskOutcome> decide(ApprovalAsk ask, ApprovalChoice choice) async {
    _check('decide ${choice.name}');
    if (!_isOpen(ask)) return AskOutcome.tooLate;
    settle(ask, choice: choice);
    return AskOutcome.accepted;
  }

  @override
  Future<AskOutcome> answer(
    QuestionAsk ask,
    Map<String, List<String>>? answers,
  ) async {
    if (delay case final delay?) await delay;
    _check('answer');
    if (!_isOpen(ask)) return AskOutcome.tooLate;
    settle(ask, answers: answers ?? const {});
    return AskOutcome.accepted;
  }

  bool _isOpen(Ask ask) => items.any(
    (item) => item is AskItem && item.id == ask.id && item.state is AskOpen,
  );

  @override
  Future<void> setModel(ModelOption model) async {
    _check('setModel ${model.id}');
    update(modelId: model.id, modelName: model.name);
  }

  @override
  Future<void> setEffort(String effort) async {
    _check('setEffort $effort');
    update(effort: effort);
  }

  @override
  Future<void> compact() async {
    _check('compact');
    add(ChatNotice(id: _newId(), kind: NoticeKind.compacted));
  }

  List<CommandOption> commandOptions = const [
    CommandOption(name: 'compact', description: 'Summarize this chat'),
    CommandOption(
      name: 'model',
      description: 'Choose another model',
      argumentHint: '<name>',
    ),
  ];

  /// What [run] returns.
  CommandReply commandReply = const CommandDone();

  @override
  Future<List<CommandOption>> commands() async {
    if (delay case final delay?) await delay;
    return commandOptions;
  }

  @override
  Future<CommandReply> run(String line) async {
    if (delay case final delay?) await delay;
    _check('run $line');
    return commandReply;
  }

  @override
  void close() {}

  ChatSummary get summary => ChatSummary(
    ref: ref,
    title: details.value.title,
    preview: _preview,
    origin: origin,
    channel: channel,
    lastActiveAt: lastActiveAt,
    isRunning: details.value.isRunning,
    needsAnswer: items.any((item) => item is AskItem && item.state is AskOpen),
    isPinned: isPinned,
    isArchived: isArchived,
    isUnread: isUnread,
  );

  String? get _preview {
    for (final item in items.reversed) {
      final text = switch (item) {
        UserMessage(:final text) => text,
        AgentReply(:final text) => text,
        _ => '',
      };
      if (text.isNotEmpty) return plainLine(text);
    }
    return null;
  }
}

/// Bytes from memory.
final class FakeFile extends ChatFile {
  const FakeFile({
    required super.id,
    required super.name,
    required super.mimeType,
    this.bytes = const [],
    super.size,
    super.width,
    super.height,
    super.duration,
    this.trouble,
  });

  final List<int> bytes;

  /// Thrown instead of giving the bytes.
  final Trouble? trouble;

  @override
  Stream<List<int>> open() async* {
    if (trouble case final trouble?) throw trouble;
    yield bytes;
  }
}
