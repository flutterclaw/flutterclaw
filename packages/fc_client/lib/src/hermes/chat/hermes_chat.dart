import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:logging/logging.dart';

import '../../api/agents.dart';
import '../../api/chat.dart';
import '../../api/chat_handle.dart';
import '../../api/files.dart';
import '../../api/timeline.dart';
import '../../api/trouble.dart';
import '../../ports/memory.dart';
import '../../ports/outbox.dart';
import '../../timeline/side_book.dart';
import '../../timeline/timeline_book.dart';
import '../asks/ask_book.dart';
import '../chats/chat_directory.dart';
import '../line.dart';
import 'chat_asks.dart';
import 'chat_choices.dart';
import 'chat_facts.dart';
import 'chat_page.dart';
import 'chat_sync.dart';
import 'chat_view.dart';
import 'handovers.dart';
import 'moved_turn.dart';
import 'own_gateway.dart';
import 'remote_file.dart';
import 'side_requests.dart';
import 'synced_chat.dart';

/// What the open chats of one machine share.
typedef ChatSurroundings = ({
  String machineId,
  HermesLine line,
  AskBook asks,
  ClientMemory memory,
  Outbox outbox,
  ChatChoices choices,
  Handovers handovers,
  ChatDirectory directory,
  SideRequests sides,
  Clock clock,
});

/// An open chat of a Hermes server. Everybody who has it open shares it.
///
/// It brings together what the machine stores and says, what this phone is
/// sending, and what it remembers from the last time.
final class HermesChat implements SyncedChat {
  HermesChat(this.around, this._ref, this._agent)
    : temporaryId = _ref.isUnborn ? _ref.chatId : null {
    final page = _kept = _ref.isUnborn ? null : around.memory.page(_ref);
    book = TimelineBook(
      file: _fileOf,
      clock: around.clock,
      keys: ChatPage.keysOf(page),
    );
    asks = ChatAsks(
      book,
      around.asks.given,
      chatRef: () => _ref,
      findRequest: around.line.connection.findRequest,
      clock: around.clock,
      onChanged: view.show,
    );
    if (_ref.isUnborn) {
      _naming = around.outbox.refOf(_ref).changes.listen(_named);
    } else {
      _startSync();
    }
    if (page != null) {
      ChatPage.show(page, book, facts);
      _sync!.pages.isAtStart = ChatPage.isStart(page);
      isRemembered = page.rows.isNotEmpty;
    }
    _followOutbox();
    _followSides();
  }

  static final Logger _log = Logger('fc.client.hermes.chat');

  final ChatSurroundings around;
  ChatRef _ref;
  AgentSummary _agent;

  /// The id it had before the machine knew it.
  final String? temporaryId;

  @override
  late final TimelineBook book;
  final ChatFacts facts = ChatFacts();
  late final ChatAsks asks;
  final MovedTurn moved = MovedTurn();
  late final ChatView view = ChatView(this);

  /// Null while only this phone knows the chat.
  ChatSync? get sync => _sync;
  ChatSync? _sync;

  StreamSubscription<List<Outgoing>>? _sending;
  StreamSubscription<ChatRef>? _naming;
  StreamSubscription<int>? _asides;

  /// Those who have the chat on the screen.
  final Set<Object> _viewers = {};

  /// Messages that the agent will not get: commands that were sent like
  /// messages, and what the user takes back.
  final Set<String> _withdrawn = {};

  /// The last row that was reported as read.
  int? _readRow;

  /// What is shown was remembered from the last time.
  bool isRemembered = false;

  /// What the phone has of this chat for the next time.
  RememberedPage? _kept;
  bool _isClosed = false;

  ChatRef get ref => _ref;
  AgentSummary get agent => _agent;

  /// What was asked beside the conversation.
  SideBook get sides => around.sides.of(_ref.chatId);

  /// The items of the conversation itself, once they are known.
  List<TimelineItem>? get itemsNow =>
      isCurrent || _ref.isUnborn || isRemembered ? book.items : null;

  @override
  bool get isRunning => facts.isRunning;

  /// The machine knows the chat, and everything it told of it is here.
  bool get isCurrent => _sync?.isCurrent ?? false;

  ChatFile _fileOf(String path, {required String anchor, String? mimeType}) =>
      RemoteFile(
        path: path,
        anchor: anchor,
        mimeType: mimeType,
        line: around.line,
        sessionId: _ref.chatId,
        profile: _ref.agentId,
      );

  void _startSync() => _sync = ChatSync(
    this,
    around.line,
    sessionId: _ref.chatId,
    profile: _ref.agentId,
  )..connectionChanged(around.line.connection.state);

  void _followOutbox() {
    unawaited(_sending?.cancel());
    final outgoing = around.outbox.of(_ref);
    _sending = outgoing.changes.listen((_) => _takeOutgoing());
    _takeOutgoing();
  }

  void _followSides() {
    unawaited(_asides?.cancel());
    _asides = sides.revision.changes.listen((_) => view.show());
  }

  void _takeOutgoing() {
    _placeOutgoing();
    view.show();
  }

  void _placeOutgoing() {
    final outgoing = around.outbox.of(_ref).value;
    book.setOutgoing(outgoing, withdrawn: _withdrawn);
    for (final own in outgoing) {
      if (around.handovers.isRepeated(own.id)) {
        book.waiting.setUnclear(own.id, isUnclear: true);
      }
      // The answer was lost, and sending it again failed.
      if (own.state is! NotSent || !book.isPlaced(own.id)) continue;
      unawaited(around.outbox.takeBack(own.id));
    }
  }

  /// The machine was done with the own message [id] when it was sent again. No
  /// event follows, so only the rows say whether the chat still has it.
  Future<void> wasFinished(String id) async {
    try {
      final outgoing = around.outbox.of(_ref);
      if (outgoing.value.any((own) => own.id == id)) {
        await outgoing.changes.firstWhere(
          (outgoing) => outgoing.every((own) => own.id != id),
        );
      }
      await readAgain();
    } on Object catch (error) {
      _log.info('Reading a finished message failed: ${error.runtimeType}');
    }
  }

  /// The machine gave the chat its id.
  void _named(ChatRef ref) {
    if (_isClosed || ref.isUnborn) return;
    unawaited(_naming?.cancel());
    _ref = ref;
    if (_viewers.isNotEmpty) around.line.connection.focusedSession = ref.chatId;
    _followOutbox();
    _followSides();
    _startSync();
  }

  // What comes from the machine.

  /// The agent may have another name or face now.
  void takeAgents(List<AgentSummary> all) {
    for (final agent in all) {
      if (agent.id != _ref.agentId || agent == _agent) continue;
      _agent = agent;
      view.show();
    }
  }

  void connectionChanged(HermesConnectionState state) =>
      _sync?.connectionChanged(state);

  void receive(HermesFrame frame) {
    // It is no part of the conversation, so it does not wait for its rows.
    if (frame.event case final SideTaskCompleteEvent event) {
      return around.sides.take(_ref, event, items: itemsNow);
    }
    _sync?.receive(frame);
  }

  @override
  void eventsLost() => sides.lose();

  @override
  void takeState(HermesSnapshot snapshot) {
    book.isOwnGateway = around.line.connection.isOfThisApp;
    facts.takeSnapshot(snapshot);
    book.setPending(facts.pending, isHeld: facts.isHeld);
    if (snapshot.todos case final todos?) book.setTodos(todos);
  }

  @override
  void takeWaits(HermesSnapshot snapshot) {
    asks.takeOpen(snapshot.prompts);
    if (snapshot.waitNotice case final line?) book.joinWait(line);
  }

  @override
  void takeOpenRequests() => around.line.connection.openServerRequests
      .where((request) => request.sessionId == _ref.chatId)
      .forEach(asks.takeRequest);

  @override
  void takeEvent(HermesFrame frame, {bool isNews = true}) {
    final event = frame.event;
    var hasChanged = book.apply(
      event,
      generation: frame.executionGeneration,
      admissionId: frame.admissionId,
    );
    if (asks.take(frame)) hasChanged = true;
    if (isNews && moved.take(event, _ref)) hasChanged = true;
    if (isNews && _takeNews(event)) hasChanged = true;
    if (hasChanged) view.show(isUrgent: !_comesOften(event));
  }

  bool _takeNews(HermesEvent event) {
    switch (event) {
      case SessionInfoEvent():
        facts.apply(event);
        book.setPending(facts.pending, isHeld: facts.isHeld);
      case MessageStartEvent() || MessageCompleteEvent():
        facts.setRunning(
          book.isRunning,
          since: facts.runningSince ?? around.clock.now(),
        );
        view.suggestions.value = const [];
        if (!book.isRunning) asks.takeOpen(const []);
      case PromptSuggestionEvent(:final text):
        view.suggestions.value = [text];
        return false;
      case NoticeEvent(:final message):
        book.addNotice(NoticeKind.message, message);
      case TurnErrorEvent(:final message) when !book.isRunning:
        book.addNotice(NoticeKind.warning, message);
      default:
        return facts.apply(event);
    }
    return true;
  }

  static bool _comesOften(HermesEvent event) => switch (event) {
    ToolProgressEvent() ||
    TerminalOutputEvent() ||
    SubagentEvent() ||
    StatusUpdateEvent() => true,
    _ => false,
  };

  @override
  void endWasRead() {
    _remember();
    _markRead();
  }

  /// Keeps the end of the chat for the next time.
  void _remember() {
    final sync = _sync;
    if (sync == null || !sync.isCurrent || sync.isGone) return;
    final page = ChatPage.of(book, facts, isAtStart: sync.pages.isAtStart);
    // The rows of the first turn were not read yet.
    final isMissing =
        page.rows.isEmpty &&
        book.items.isNotEmpty &&
        book.waiting.unreadNotes.isEmpty;
    // Looking at a chat is no reason to write.
    if (isMissing || page.isSameAs(_kept)) return;
    around.memory.savePage(_ref, _kept = page);
  }

  /// Shows the end of the chat as the machine has it now, unless events are lost
  /// meanwhile. Then this is false, and it is shown later.
  Future<bool> readAgain() async => await _sync?.readNow() ?? false;

  /// The last turn could not be remembered yet.
  bool get hasUnread => _sync?.hasUnread ?? false;

  /// Something is asked beside the conversation, or on its way to the machine
  /// for that.
  bool get isAsking =>
      sides.isWaiting || around.outbox.of(_ref).value.any(_asksAside);

  bool _asksAside(Outgoing own) =>
      SideRequests.isIn(own.message.text) && around.handovers.isCommand(own.id);

  /// Completes when nothing [isAsking].
  Future<void> untilAsked() async {
    final outgoing = around.outbox.of(_ref);
    if (outgoing.value.any(_asksAside)) {
      await outgoing.changes.firstWhere(
        (all) => !all.any(_asksAside),
        orElse: () => const [],
      );
    }
    await sides.settled();
  }

  /// Reads the last turn, so that it is there the next time.
  Future<void> readUnread() async {
    try {
      await _sync?.readUnread();
    } on Object catch (error) {
      _log.info('Reading the last turn failed: ${error.runtimeType}');
    }
  }

  @override
  void syncChanged() => view.show();

  // What the user does.

  /// [viewer] has the chat on the screen, or not any more.
  void setVisible(Object viewer, {required bool isVisible}) {
    if (isVisible) {
      if (!_viewers.add(viewer) || _ref.isUnborn) return;
      around.line.connection.focusedSession = _ref.chatId;
      _markRead();
    } else if (_viewers.remove(viewer) && _viewers.isEmpty) {
      final connection = around.line.connection;
      if (connection.focusedSession != _ref.chatId) return;
      connection.focusedSession = null;
    }
  }

  /// Does something that must not happen later, when nobody expects it any more:
  /// it fails while there is no connection.
  Future<T> now<T>(Future<T> Function() work) {
    around.line.requireConnected();
    return around.line.attempt(work);
  }

  /// Makes a [change] that the machine refuses while this phone does not know
  /// the newest state of the chat. Then it is made once more, if it [isStill]
  /// right.
  Future<T> onNewest<T>(
    Future<T> Function() change, {
    Future<bool> Function()? isStill,
  }) async {
    try {
      return await change();
    } on RpcError catch (error) {
      final line = around.line;
      if (line.troubleOf(error).kind != TroubleKind.changed) rethrow;
      await line.connection.reloadSession(_ref.chatId);
      if (!(await isStill?.call() ?? true)) rethrow;
      return change();
    }
  }

  /// Completes when the agent does not work any more.
  Future<void> untilIdle() async {
    if (!isRunning) return;
    await view.details.changes.firstWhere(
      (details) => !details.isRunning,
      orElse: () => throw const CancelledException('The chat was closed'),
    );
  }

  /// Tells the machine that the user has seen the end of the chat.
  void _markRead() {
    final row = book.stretches.lastRow;
    if (_viewers.isEmpty || !isCurrent || row == null || row == _readRow) {
      return;
    }
    _readRow = row;
    final (sessionId, profile) = (_ref.chatId, _ref.agentId);
    final line = around.line;
    unawaited(
      line.api.sessions
          .edit(sessionId, profile: profile, isUnread: false)
          .onError<HermesUnsupported>(
            (_, _) => line.gateway.sessions.changes.setFlags(
              sessionId,
              unread: false,
              profile: profile,
            ),
          )
          .then<void>(
            (_) {},
            onError: (Object error) {
              _readRow = null;
              _log.info('Marking as read failed: ${error.runtimeType}');
            },
          ),
    );
  }

  /// Chats whose answers also go to their messenger, by their ids.
  static const String _sharedChats = 'shared_chats';

  /// What the user chose, see [ChatDetails.isShared].
  bool get isShared => facts.messenger != null && _isShared;

  late bool _isShared =
      around.memory.fact(_ref.machineId, _sharedChats)?.flag(_ref.chatId) ??
      false;

  void setShared({required bool isShared}) {
    if (facts.messenger == null) return;
    _isShared = isShared;
    final memory = around.memory;
    final others = memory.fact(_ref.machineId, _sharedChats) ?? const {};
    memory.setFact(_ref.machineId, _sharedChats, {
      for (final MapEntry(:key, :value) in others.entries)
        if (key != _ref.chatId) key: value,
      if (isShared) _ref.chatId: true,
    });
    view.showNow();
  }

  void saveDraft(ChatMessage message) {
    around.memory.saveDraft(_ref, message.isEmpty ? null : message);
    view.draft.value = message;
  }

  /// Sends [message], in the place of the item [insteadOf] if there is one.
  /// Returns what the outbox has of it, whose id is also that of the item in
  /// all other cases.
  Outgoing say(
    ChatMessage message, {
    SendMode mode = SendMode.now,
    String? insteadOf,
  }) {
    final outgoing = around.outbox.add(_ref, message, mode: mode);
    moved.said(outgoing.id);
    if (insteadOf != null) book.keys.setName(outgoing.id, insteadOf);
    view.suggestions.value = const [];
    _placeOutgoing();
    view.showNow();
    return outgoing;
  }

  /// Adds a line of the machine that belongs to nothing that was said.
  void tell(NoticeKind kind, String text) {
    if (text.trim().isEmpty) return;
    book.addNotice(kind, text);
    view.show();
  }

  /// Shows what a command had to say.
  void showResult(HermesCommandResult result) {
    if (result.notice case final notice?) tell(NoticeKind.message, notice);
    if (result.output case final output?) {
      tell(NoticeKind.commandOutput, output);
    }
  }

  /// Takes the message [id] out of the outbox, if it is not too late.
  Future<ChatMessage?> takeOut(String id) async {
    _withdrawn.add(id);
    final message = await around.outbox.takeBack(id);
    if (message == null) _withdrawn.remove(id);
    return message;
  }

  /// The message [id] was a command, and there is nothing to tell the agent.
  void commandRan(String id, HermesCommandResult result) {
    _withdrawn.add(id);
    if (result.type == 'prefill') {
      saveDraft(ChatMessage(text: result.message ?? ''));
    }
    showResult(result);
    view.show();
  }

  /// The message [id] was asked beside the conversation instead.
  void askedAside(String id) {
    _withdrawn.add(id);
    _placeOutgoing();
    view.show();
  }

  /// The machine gave the message [id] to the turn with the number [generation],
  /// and stores it as [storedAs], if it says so.
  void noteSteering(String id, {int? generation, String? storedAs}) {
    void mark({required bool isBehind}) => book.markSteering(
      id,
      generation: generation,
      storedAs: storedAs,
      isBehind: isBehind,
    );
    final isBehind = !(_sync?.isFollowing ?? false);
    mark(isBehind: isBehind);
    if (isBehind) _sync?.postpone(() => mark(isBehind: false));
    view.show();
    // Nobody else tells of it until the agent has read it.
    _remember();
  }

  /// The message [itemId] while this phone is sending it.
  Outgoing? outgoingOf(String itemId) => around.outbox
      .of(_ref)
      .value
      .where((outgoing) => book.keys.nameOf(outgoing.id) == itemId)
      .firstOrNull;

  Future<void> loadOlder() async {
    await _sync?.loadOlder();
    view.showNow();
  }

  void retry() {
    around.line.connection.retryNow();
    _sync?.retry();
  }

  void close() {
    if (_isClosed) return;
    _remember();
    _isClosed = true;
    unawaited(_sending?.cancel());
    unawaited(_naming?.cancel());
    unawaited(_asides?.cancel());
    for (final viewer in [..._viewers]) {
      setVisible(viewer, isVisible: false);
    }
    _sync?.close();
    asks.close();
    view.close();
  }
}
