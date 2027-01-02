part of 'fake_chat.dart';

/// What a chat holds, and how a test changes it from the side of the machine.
abstract base class _FakeChatSheet {
  _FakeChatSheet({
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
    this.failedAt,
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
       ) {
    listed();
  }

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
  DateTime? failedAt;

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

  final LiveValue<Timeline> timeline;

  final LiveValue<ChatDetails> details;

  final LiveValue<ChatMessage> draft = LiveValue(const ChatMessage());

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
    String? modelProvider,
    String? modelName,
    String? effort,
    int? contextUsed,
    int? contextLimit,
    int? contextSummaryAt,
    bool? isRunning,
    DateTime? runningSince,
    bool? isReadOnly,
    MessengerChat? messenger,
    bool? isShared,
    ChatRef? continuesIn,
  }) {
    final now = details.value;
    final running = isRunning ?? now.isRunning;
    details.value = ChatDetails(
      agent: now.agent,
      ref: ref.isUnborn ? null : ref,
      title: title ?? now.title,
      modelId: modelId ?? now.modelId,
      modelProvider: modelProvider ?? now.modelProvider,
      modelName: modelName ?? now.modelName,
      effort: effort ?? now.effort,
      contextUsed: contextUsed ?? now.contextUsed,
      contextLimit: contextLimit ?? now.contextLimit,
      contextSummaryAt: contextSummaryAt ?? now.contextSummaryAt,
      isRunning: running,
      runningSince: running ? runningSince ?? now.runningSince : null,
      isReadOnly: isReadOnly ?? now.isReadOnly,
      messenger: messenger ?? now.messenger,
      isShared: isShared ?? now.isShared,
      continuesIn: continuesIn ?? now.continuesIn,
      summary: now.summary,
    );
    _changed();
  }

  void _check(String call) {
    calls.add(call);
    final trouble = nextTrouble;
    nextTrouble = null;
    if (trouble != null) throw trouble;
  }

  /// Tells the page of the chat what the lists show.
  void listed() {
    final next = ref.isUnborn ? null : summary;
    if (details.value.summary == next) return;
    details.value = details.value.withSummary(next);
  }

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
    failedAt: failedAt,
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

  /// The lists of the machine show something else now.
  void _changed();
}

/// The agent of a [FakeChat].
base mixin _FakeTurns on _FakeChatSheet {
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
          failedAt = failure.at ?? DateTime.now();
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
}
