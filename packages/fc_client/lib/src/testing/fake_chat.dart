import 'dart:async';

import '../api/agents.dart';
import '../api/asks.dart';
import '../api/chat.dart';
import '../api/chat_handle.dart';
import '../api/live.dart';
import '../api/live_text.dart';
import '../api/models.dart';
import '../api/plain_line.dart';
import '../api/timeline.dart';
import '../api/trouble.dart';
import 'beats.dart';
import 'fake_machine.dart';

part 'fake_chat_turns.dart';

/// A chat that plays scripts. Tests change it from the side of the machine with
/// [show], [play] and [update], and look at what the screen did.
final class FakeChat extends _FakeChatSheet
    with _FakeTurns
    implements ChatHandle {
  FakeChat({
    required super.machine,
    required super.agent,
    required super.ref,
    super.title,
    super.items,
    super.details,
    super.origin,
    super.channel,
    super.lastActiveAt,
    super.isPinned,
    super.isUnread,
    super.isArchived,
    super.failedAt,
  });

  @override
  void _changed() => machine.chatChanged(this);

  @override
  set isVisible(bool value) {
    _visible = value;
    if (value) isUnread = false;
  }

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
  Future<void> readOutput(String stepId) async =>
      calls.add('readOutput $stepId');

  @override
  void retry() => calls.add('retry');

  @override
  String send(ChatMessage message, {SendMode mode = SendMode.now}) {
    calls.add('send');
    sent.add(message);
    failedAt = null;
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
    _changed();
    if (isUp && !isRunning && scripts.isNotEmpty) {
      final script =
          scripts[_turn < scripts.length ? _turn : scripts.length - 1];
      _turn++;
      unawaited(play(script));
    }
    return id;
  }

  @override
  void setShared({required bool isShared}) {
    calls.add('setShared $isShared');
    update(isShared: isShared);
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

  /// What the machine has started with stays, as with a real outbox.
  @override
  Future<ChatMessage?> takeBack(String itemId) async {
    if (delay case final delay?) await delay;
    _check('takeBack $itemId');
    for (final item in items) {
      if (item is UserMessage && item.id == itemId) {
        if (item.send is Sent || item.send is Sending) return null;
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
    settle(ask, answers: answers);
    return AskOutcome.accepted;
  }

  bool _isOpen(Ask ask) => items.any(
    (item) => item is AskItem && item.id == ask.id && item.state is AskOpen,
  );

  @override
  Future<void> setModel(ModelOption model) async {
    _check('setModel ${model.id}');
    update(
      modelId: model.id,
      modelProvider: model.provider,
      modelName: model.name,
    );
  }

  @override
  void keepModel() => _check('keepModel');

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
}
