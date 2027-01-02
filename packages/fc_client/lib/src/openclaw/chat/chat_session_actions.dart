part of 'chat_session.dart';

/// What the user can do in an open chat.
base mixin _ChatActions on _ChatSessionBase implements ChatHandle {
  @override
  void saveDraft(ChatMessage message) {
    _around.core.context.memory.saveDraft(
      _ref,
      message.isEmpty ? null : message,
    );
    draft.value = message;
  }

  @override
  set isVisible(bool value) {
    _isVisible = value;
    _markRead();
  }

  @override
  Future<void> loadOlder() async {
    final chat = _chat;
    final offset = _log_.olderOffset;
    if (chat == null || offset == null || _isLoadingOlder) return;
    _isLoadingOlder = true;
    _refresh();
    try {
      final page = await chat.loadOlder(offset);
      if (_isClosed || !identical(chat, _chat)) return;
      _log_.prepend(page);
    } on OpenClawException catch (error) {
      throw openClawTrouble(error);
    } finally {
      _isLoadingOlder = false;
      _refresh();
    }
  }

  /// A gateway of OpenClaw has no way to ask for one message.
  @override
  Future<void> readOutput(String stepId) async {}

  @override
  void retry() {
    _around.core.retry();
    unawaited(_chat?.reload());
  }

  @override
  String send(ChatMessage message, {SendMode mode = SendMode.now}) {
    final outgoing = _around.core.context.outbox.add(_ref, message, mode: mode);
    saveDraft(const ChatMessage());
    _outgoing.addWaiting(outgoing);
    _refresh();
    return 'u:${outgoing.id}';
  }

  static String _outgoingId(String itemId) =>
      itemId.startsWith('u:') ? itemId.substring(2) : itemId;

  @override
  void resend(String itemId) =>
      _around.core.context.outbox.resend(_outgoingId(itemId));

  @override
  Future<ChatMessage?> takeBack(String itemId) async {
    final id = _outgoingId(itemId);
    if (_outgoing.isQueued(id)) return null;
    _outgoing.takingBack(id);
    final message = await _around.core.context.outbox.takeBack(id);
    if (message == null) _outgoing.keeping(id);
    return message;
  }

  @override
  Future<void> sendNow(String itemId) async {
    final run = _log_.activeRun?.state.runId;
    // What is still on this phone goes out as soon as it can.
    if (run == null || !_outgoing.isQueued(_outgoingId(itemId))) return;
    await _abort(run);
  }

  @override
  Future<void> stop() =>
      // Without a run the gateway also stops what it is asked beside the chat.
      _abort(_sides.isWaiting ? _log_.activeRun?.state.runId : null);

  Future<void> _abort(String? runId) async {
    final chat = _chat;
    if (chat == null || !_around.core.isReady) {
      throw const Trouble(TroubleKind.unreachable);
    }
    try {
      await chat.abort(runId: runId);
    } on OpenClawException catch (error) {
      throw openClawTrouble(error);
    }
  }

  @override
  /// The gateway holds nothing back after a stop, so there is nothing to
  /// release.
  Future<void> goOn() async {}

  @override
  Future<void> edit(String itemId, ChatMessage message) async => unsupported();

  @override
  Future<ChatRef> branch(String itemId) async => unsupported();

  @override
  /// The gateway cannot take back an answer: the message is said again.
  Future<void> regenerate() async {
    final last = _log_.rows.lastWhereOrNull((r) => r.role == ChatRole.user);
    final text = last?.text ?? '';
    if (text.trim().isEmpty || last!.media.isNotEmpty) {
      unsupported('A message with files cannot be repeated');
    }
    send(ChatMessage(text: text));
  }

  @override
  Future<AskOutcome> decide(ApprovalAsk ask, ApprovalChoice choice) =>
      _around.asks.decide(ask, choice);

  @override
  Future<AskOutcome> answer(
    QuestionAsk ask,
    Map<String, List<String>>? answers,
  ) => _around.asks.answer(ask, answers);

  /// Not offered: see `openclaw.md`.
  @override
  void setShared({required bool isShared}) {}

  @override
  Future<void> setModel(ModelOption model) => _choose(model: model.id);

  /// An OpenClaw server takes every model without a question.
  @override
  void keepModel() {}

  @override
  Future<void> setEffort(String effort) => _choose(effort: effort);

  Future<void> _choose({String? model, String? effort}) async {
    if (isUnborn) {
      _around.settings.choose(_ref.chatId, model: model, effort: effort);
      _publishDetails();
      return;
    }
    await _around.core.ask(
      (gateway) => gateway.sessions.patch(
        _ref.chatId,
        SessionPatch(
          model: model == null ? const Keep() : SetTo(model),
          thinkingLevel: effort == null ? const Keep() : SetTo(effort),
        ),
      ),
    );
    await _describe();
  }

  @override
  Future<void> compact() async {
    if (isUnborn) return;
    await _around.core.ask(
      (gateway) => gateway.connection.request(
        'sessions.compact',
        params: {'key': _ref.chatId},
        // Summarizing takes as long as the model needs for it.
        timeout: const Duration(minutes: 5),
      ),
    );
  }

  @override
  Future<List<CommandOption>> commands() async {
    final gateway = _around.core.gateway;
    if (gateway == null ||
        !(gateway.connection.hello?.offers('commands.list') ?? false)) {
      return const [];
    }
    return commandsFrom(
      await _around.core.ask(
        (g) => g.connection.request(
          'commands.list',
          params: {
            'agentId': _ref.agentId,
            'includeArgs': true,
            if (!isUnborn) 'sessionKey': _ref.chatId,
          },
          isIdempotent: true,
        ),
      ),
    );
  }

  @override
  /// Commands are messages here; the gateway answers in the chat. A question
  /// beside the chat is none. Only the gateway can say what it is about while
  /// it does not have the chat.
  Future<CommandReply> run(String line) async {
    final question = SideQuestions.questionIn(line);
    if (question != null && question.isEmpty) {
      return CommandFillsComposer('${line.trim()} ');
    }
    if (question != null && !isUnborn) {
      _around.sides.ask(_ref.chatId, question, items: _itemsNow);
      _refresh();
      return const CommandDone();
    }
    send(ChatMessage(text: line.trim()));
    return const CommandDone();
  }
}
