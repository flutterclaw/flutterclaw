import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../adapter/channel_event.dart';
import 'access_policy.dart';
import 'batcher.dart';
import 'channel_rules.dart';
import 'chat_commands.dart';
import 'chat_origin.dart';
import 'file_intake.dart';
import 'keyed_mutex.dart';
import 'last_words.dart';
import 'old_chats.dart';
import 'outlets.dart';
import 'owner_link.dart';
import 'plain_answers.dart';
import 'prompt_desk.dart';
import 'questions.dart';
import 'quoted_files.dart';
import 'sender_desk.dart';
import 'stranger_brake.dart';
import 'thread_talks.dart';
import 'unreadable_notice.dart';
import 'work_guard.dart';

final Logger _log = Logger('fc.channels.inbox');

/// How long after it was written a message can still be corrected once the agent
/// has answered it. Each correction costs an answer.
const Duration _correctable = Duration(minutes: 15);

/// Decides what becomes of everything that arrives on one channel.
///
/// Within a chat everything happens in the order of arrival. [receive]
/// completes when the event cannot be lost any more, which is long before the
/// agent has answered.
final class Inbox {
  Inbox(
    this._runtime, {
    required this._desk,
    required this._lastWords,
    required this._strangers,
    required this._ownerLink,
    required this._onOwner,
    required this._brake,
    required this._oldChats,
    required this._talks,
    required this._questions,
    required this._outlets,
    required this._guard,
    required this._rules,
    required this._ownId,
    required this._clock,
    required Duration partsWindow,
  }) {
    _batcher = Batcher(onBatch: _admit, quiet: partsWindow, clock: _clock);
  }

  final ClawRuntime _runtime;
  final PromptDesk _desk;
  final LastWords _lastWords;
  final SenderDesk _strangers;
  final OwnerLink _ownerLink;

  /// Hears of the message with which somebody has become an owner.
  final void Function(MessageReceived message) _onOwner;
  final StrangerBrake _brake;
  final OldChats _oldChats;
  final ThreadTalks _talks;
  final Questions _questions;
  final Outlets _outlets;
  final WorkGuard _guard;
  final ChannelRules Function() _rules;
  final String? Function() _ownId;
  final Clock _clock;

  late final FileIntake _files = FileIntake(_runtime, _clock);
  late final QuotedFiles _quotedFiles = QuotedFiles(
    _runtime,
    _files,
    channel: _channel,
  );
  late final ChatCommands _commands = ChatCommands(
    _runtime,
    _desk,
    _questions,
    _talks,
  );
  late final UnreadableNotice _unreadable = UnreadableNotice(
    _runtime,
    _desk,
    clock: _clock,
  );
  late final Batcher _batcher;
  final KeyedMutex<ChatKey> _chats = KeyedMutex();
  final Map<String, Future<void>> _inFlight = {};
  final Map<ChatKey, CancelToken> _downloads = {};
  final Set<Future<void>> _tasks = {};
  CancelToken _connection = CancelToken.never;

  /// When somebody who may write did so for the last time.
  DateTime? get lastActivityAt => _lastActivityAt;
  DateTime? _lastActivityAt;

  String get _channel => _desk.channel;

  /// Takes care of [event]. Completes when it is on disk or not wanted; an error
  /// means that the service must send it again. [connection] is the one that
  /// brought it.
  Future<void> receive(ChannelEvent event, CancelToken connection) {
    _connection = connection;
    // A service that hears nothing for a while repeats itself.
    if (_inFlight[event.id] case final work?) return work;
    final work = _receive(event);
    _inFlight[event.id] = work;
    return work.whenComplete(() => _inFlight.remove(event.id));
  }

  /// Stores what still waits for more to come.
  void flush() => _batcher.flushAll();

  /// Completes when nothing is being worked on.
  Future<void> get settled async {
    flush();
    while (_tasks.isNotEmpty || _inFlight.isNotEmpty) {
      await Future.wait([
        for (final work in [..._tasks, ..._inFlight.values])
          work.then<void>((_) {}, onError: (_) {}),
      ]);
    }
  }

  /// A mistake of the program would happen again with the same event. Without an
  /// end here it would close every connection from now on.
  Future<void> _receive(ChannelEvent event) async {
    try {
      await _sort(event);
    } on Error catch (error, stack) {
      _log.severe('$_channel: an event was given up', error.runtimeType, stack);
      _desk.markHandled(event);
    }
  }

  Future<void> _sort(ChannelEvent arrived) async {
    if (_desk.isHandled(arrived)) return;
    final code = OwnerLink.codeIn(arrived);
    // From here on nobody sees it, good or not: neither a model nor the card
    // about a stranger.
    final said = code == null
        ? arrived
        : (arrived as MessageReceived).saying('/start');
    await _oldChats.settle(said);
    final rules = _rules();
    final event = _talks.understand(said, rules);
    final access = decideAccess(
      event,
      rules,
      ownId: _ownId(),
      now: _clock.now(),
      agentName: _agentFor(event.chat, rules)?.name,
    );
    if (event is MessageReceived && event.isUnreadable) {
      if (access == Access.run && rules.mayWrite(event.sender)) {
        await _unreadable.answer(event);
      }
      return;
    }
    // Spent wherever it turns up. Others can have read it in a group.
    final proof = code == null ? null : _ownerLink.take(code);
    if (proof != null &&
        event is MessageReceived &&
        event.chat.kind == ChatKind.direct &&
        (access == Access.run || access == Access.askOwner)) {
      return _recognize(event, proof);
    }
    switch (access) {
      case Access.drop:
        // Only the first part of a long text or an album names the agent.
        if (event is MessageReceived &&
            rules.mayWrite(event.sender) &&
            _batcher.isContinuedBy(event)) {
          return _collect(event);
        }
        _log.fine('$_channel: an event was not wanted');
      case Access.askOwner:
        _knock(event as MessageReceived);
      case Access.contextOnly:
        final message = event as MessageReceived;
        // The rest of a long text or of an album names nobody any more.
        if (_batcher.isContinuedBy(message)) return _collect(message);
        if (_isAnswer(message) && await _answer(message)) return;
        _tellRoutines(message);
        _desk.overheard.add(message);
      case Access.run:
        _lastActivityAt = _clock.now();
        if (event.chat.kind == ChatKind.direct) {
          if (rules.isOwner(event.sender)) {
            await _takeAsOwn(event.chat, rules);
          } else if (!rules.saysOwners && event is MessageReceived) {
            _strangers.greet(event);
          }
        }
        final isStranger =
            event.chat.kind == ChatKind.direct && !rules.mayWrite(event.sender);
        await _accept(
          // In a conversation of its own, so that nothing that a friend was told
          // comes up once they are not let in any more.
          isStranger
              ? event.inChat(event.chat.withKind(ChatKind.stranger))
              : event,
          rules,
        );
    }
  }

  /// The sender of [message] has the link that the phone made for its owner.
  Future<void> _recognize(MessageReceived message, OwnerCode proof) async {
    try {
      await _strangers.recognize(message.sender);
    } on Object {
      _ownerLink.putBack(proof);
      rethrow;
    }
    _lastActivityAt = _clock.now();
    _desk.markHandled(message);
    _onOwner(message);
    await _desk.tell(message, _strangers.welcome);
  }

  /// Goes on with the conversation the owner had in [chat] before anybody knew
  /// that it was them, when everybody could write. One that is there as the
  /// owner's own, such as that of version 1, has more to say.
  Future<void> _takeAsOwn(ChatRef chat, ChannelRules rules) async {
    final agent = _agentFor(chat, rules);
    if (agent == null) return;
    final own = chatRouteOf(agent.id, _channel, chat);
    if (_runtime.sessions.findByKey(own.key) != null) return;
    await _runtime.sessions.moveChat(
      chatRouteOf(agent.id, _channel, chat.withKind(ChatKind.stranger)),
      to: own,
    );
  }

  /// Whether a message of somebody else is one too many. The parts of one count
  /// once. A friend can have an agent as well, so being let in is no exception.
  /// Where the owner has not said who they are, it could be them, so it takes more.
  bool _isTooMuch(MessageReceived message, ChannelRules rules) =>
      !rules.isOwner(message.sender) &&
      !_batcher.isContinuedBy(message) &&
      !_brake.take(
        message.chat,
        message.sender,
        mayBeOwner:
            !rules.saysOwners &&
            message.chat.kind != ChatKind.stranger &&
            !_strangers.isSomebodyElse(message.sender),
      );

  void _knock(MessageReceived message) {
    final reply = _strangers.knock(message, isOwnerKnown: _rules().saysOwners);
    if (reply == null) return;
    final target = _desk.targetFor(message);
    // Not through the ledger: a stranger who blocked the bot must not cause a
    // notice on the phone.
    _inBackground('A stranger was not answered', () async {
      await _outlets.run(
        target,
        (adapter, cancel) => adapter.send(
          OutgoingMessage(
            target: target,
            text: reply,
            onlyFor: message.answeredOnlyFor,
            // Whoever wants to be asked about new people wants them to know.
            isApproved: true,
          ),
          cancel: cancel,
        ),
      );
    });
  }

  Future<void> _accept(ChannelEvent event, ChannelRules rules) async {
    final agent = _agentFor(event.chat, rules);
    if (agent == null) {
      _log.warning('$_channel: the agent of a chat does not exist');
      return;
    }
    final by = principalOf(_channel, event.sender, event.chat.kind, rules);
    // Until it turns out to be for the agent, and no command and no answer.
    if (event is MessageReceived) _lastWords.forget(event);
    switch (event) {
      case StopRequested():
        _desk.markHandled(event);
        _inOrder(event.chat, 'Stopping failed', () async {
          await _commands.stop(event.chat, agent: agent);
        }, stopsDownloads: true);
      case ButtonPressed():
        _desk.markHandled(event);
        _inBackground(
          'A button did nothing',
          () => _questions.press(event, channel: _channel),
        );
      case ReactionGiven():
        _desk.markHandled(event);
        final said = _questions.saidWith(event, channel: _channel);
        if (said == null) return;
        if (!_answerPlainly(said, by: by)) await _answer(said);
      case AnsweredByOwner():
        _desk.markHandled(event);
        _inOrder(
          event.chat,
          'An answer that is too late was not stopped',
          () => _commands.drop(event.chat, agent: agent),
          stopsDownloads: true,
        );
      case MessageEdited():
        await _correct(event, agent: agent, by: by, rules: rules);
      case MessageReceived() when _isTooMuch(event, rules):
        _desk.markHandled(event);
      case MessageReceived() when ChatCommands.isCommand(event):
        await _command(event, agent: agent, by: by);
      case MessageReceived():
        if (_answerPlainly(event, by: by)) return;
        if (_isAnswer(event) && await _answer(event)) return;
        if (_meansStop(event, agent: agent, by: by)) {
          return _command(event.saying('/stop'), agent: agent, by: by);
        }
        _remind(event, by);
        if (_questions.isWaitingFor(event, channel: _channel)) {
          _inBackground(
            'A question stays open',
            () => _questions.withdraw(event, channel: _channel),
          );
        }
        _tellRoutines(event);
        await _collect(event);
    }
  }

  void _remind(MessageReceived message, Principal by) {
    final text = _questions.approvals.reminder(
      message,
      channel: _channel,
      by: by,
    );
    if (text == null) return;
    _inBackground(
      'The owner was not reminded',
      () => _desk.tell(message, text),
    );
  }

  bool _meansStop(
    MessageReceived message, {
    required AgentProfile agent,
    required Principal by,
  }) =>
      _isPlain(message) &&
      isPlainStop(message.text, language: _runtime.say.language) &&
      _commands.isWorkingFor(message, agent: agent, by: by);

  /// Takes up the new words of a message. That is done for the last one that its
  /// sender wrote to the agent, and never counts as the answer to a question:
  /// what was asked may have come after the message.
  Future<void> _correct(
    MessageEdited edit, {
    required AgentProfile agent,
    required Principal by,
    required ChannelRules rules,
  }) async {
    final message = edit.asMessage;
    final said = _lastWords.changedBy(edit);
    if (said == null ||
        _isTooMuch(message, rules) ||
        edit.at.difference(said.at) > _correctable &&
            !_commands.isWorkingFor(message, agent: agent, by: by)) {
      return _desk.markHandled(edit);
    }
    final command = ChatCommands.isCommand(message)
        ? message
        : _meansStop(message, agent: agent, by: by)
        ? message.saying('/stop')
        : null;
    if (command != null) {
      // Another change of it must not run it again.
      _lastWords.forget(message);
      return _command(command, agent: agent, by: by);
    }
    if (_batcher.correct(edit) case final stored?) {
      _lastWords.correct(edit);
      await stored;
      return _desk.markHandled(edit);
    }
    _remind(message, by);
    await _guard.during(() => _admit([message], corrects: (edit, said)));
  }

  /// Takes [message] as a yes or a no to an approval. False when it is none.
  bool _answerPlainly(MessageReceived message, {required Principal by}) {
    final answer = _questions.approvals.plainAnswer(
      message,
      channel: _channel,
      by: by,
      isForQuestion: _isAnswer(message),
    );
    if (answer == null) return false;
    // As with a command: what it allows must not happen twice.
    _desk.markHandled(message);
    _inOrder(
      message.chat,
      'A yes or no did nothing',
      () async => _desk.tell(message, await answer()),
      stopsDownloads: false,
    );
    return true;
  }

  /// A routine may wait for [message]. It hears only of people who may write
  /// here because the owner let them in, and of nothing that was meant for the
  /// app, like a command.
  void _tellRoutines(MessageReceived message) {
    if (message.chat.kind == ChatKind.stranger) return;
    if (message.shownText.isEmpty) return;
    _runtime.cron.triggers.messageCame(
      ChatMessage(
        channel: _channel,
        chat: message.chat.id,
        id: message.id,
        text: message.shownText,
        sender: message.sender.name ?? message.sender.id,
        chatName: message.chat.title ?? '',
      ),
    );
  }

  AgentProfile? _agentFor(ChatRef chat, ChannelRules rules) =>
      switch (rules.agentOf(chat)) {
        null => _runtime.agents.defaultAgent,
        final id => _runtime.agents.find(id),
      };

  /// Whether [message] is nothing but words of its sender, written directly to
  /// the agent. Only those can reach it while it works: a note says nothing of
  /// who wrote what.
  static bool _isPlain(MessageReceived message) =>
      message.chat.kind == ChatKind.direct &&
      message.files.isEmpty &&
      message.forwarded.isEmpty &&
      message.quoted == null &&
      !ChatCommands.isCommand(message);

  bool _isAnswer(MessageReceived message) =>
      message.files.isEmpty &&
      message.forwarded.isEmpty &&
      message.text.trim().isNotEmpty &&
      !ChatCommands.isCommand(message) &&
      _questions.isWaitingFor(message, channel: _channel);

  /// False when [message] turns out not to be an answer.
  Future<bool> _answer(MessageReceived message) async {
    try {
      if (!await _questions.answer(message, channel: _channel)) return false;
    } on RuntimeRefusal catch (refusal) {
      _log.info('$_channel: an answer was refused: ${refusal.reason.token}');
      return false;
    }
    _desk.markHandled(message);
    return true;
  }

  /// Runs a command once, even if the process ends in the middle: running it
  /// twice could undo or delete twice. One that is unknown or not allowed has no
  /// effect, so it can wait for its turn before it counts as received.
  Future<void> _command(
    MessageReceived message, {
    required AgentProfile agent,
    required Principal by,
  }) async {
    if (ChatCommands.nameIn(message.text) == 'stop' &&
        _commands.stopOwnCommand(message, agent: agent, by: by)) {
      _desk.markHandled(message);
      return;
    }
    final hasEffects = _commands.hasEffects(message, agent: agent, by: by);
    if (hasEffects) {
      _desk.markHandled(message);
      _inOrder(message.chat, 'A command failed', () async {
        if (!await _commands.run(message, agent: agent, by: by)) {
          await _desk.tell(
            message,
            _runtime.say('This command does not exist any more.'),
          );
        }
      }, stopsDownloads: ChatCommands.nameIn(message.text) == 'stop');
      return;
    }
    _batcher.flush(keyOf(message.chat));
    final isCommand = await _chats.run(
      keyOf(message.chat),
      () => _commands.run(message, agent: agent, by: by),
    );
    if (isCommand) {
      _desk.markHandled(message);
    } else {
      await _collect(message);
    }
  }

  Future<void> _collect(MessageReceived message) async {
    if (message.shownText.isEmpty && message.files.isEmpty) return;
    // Behind its caption, the rest of an album has nothing to correct.
    if (!ChatCommands.isCommand(message) &&
        (message.text.trim().isNotEmpty || !_batcher.isContinuedBy(message))) {
      _lastWords.note(message);
    }
    await _guard.during(() => _batcher.add(message));
  }

  /// Turns [messages] into one prompt. With [corrects] they are only what an edit
  /// says, and it has what was said before.
  Future<void> _admit(
    List<MessageReceived> messages, {
    (MessageEdited, Said)? corrects,
  }) {
    // Now, because they may write more before this is on disk.
    final placed = _talks.begin(messages, _rules());
    return _chats.run(
      keyOf(placed.last.chat),
      () => _submit(placed, corrects: corrects),
    );
  }

  Future<void> _submit(
    List<MessageReceived> messages, {
    (MessageEdited, Said)? corrects,
  }) async {
    final connection = _connection;
    final left = [
      for (final message in messages)
        if (!_desk.isHandled(message)) message,
    ];
    if (left.isEmpty) return;
    final edit = corrects?.$1;
    // Another edit with the same words may have been first.
    if (edit != null && _lastWords.isSaid(edit)) return _desk.markHandled(edit);
    // Its sender may have gone on writing since then.
    final before = edit == null
        ? null
        : _lastWords.changedBy(edit) ?? corrects?.$2;
    final MessageReceived(:chat, :sender) = left.last;
    final key = keyOf(chat);
    final rules = _rules();
    final agent = _agentFor(chat, rules);
    if (agent == null) return;
    final files = [
      for (final message in left)
        for (final file in message.files)
          message.forwarded.isEmpty ? file : file.asForwarded(),
    ];
    final downloads = _downloads[key] = connection.child();
    final worthData = _files.worthData(left, agent: agent, rules: rules);
    try {
      final fetched = files.isEmpty
          ? (attachments: const <Attachment>[], missing: const <String>[])
          : await _files.fetch(files, cancel: downloads, worthData: worthData);
      // After those of the sender, which are what they ask about first.
      final quoted = await _quotedFiles.fetch(
        left,
        agentId: agent.id,
        cancel: downloads,
        worthData: worthData,
      );
      await _desk.submit(
        left,
        agent: agent,
        by: principalOf(_channel, sender, chat.kind, rules),
        text: [
          for (final message in left)
            if (message.text.trim().isNotEmpty) message.text,
        ].join('\n'),
        attachments: [...fetched.attachments, ...quoted.attachments],
        missingFiles: fetched.missing,
        quotedFiles: quoted.notes,
        isWrittenToOwner: rules.isOwnersAccount && !rules.isOwner(sender),
        cancel: downloads,
        mayCorrect: left.every(_isPlain),
        corrected: before?.text,
      );
      if (edit != null) _lastWords.correct(edit);
    } on CancelledException {
      connection.throwIfCancelled();
      // The sender wrote /stop while the files or the thread were on their
      // way.
      left.forEach(_desk.markHandled);
    } on RuntimeRefusal catch (refusal) {
      if (_isPassing(refusal.reason)) rethrow;
      if (refusal.reason == RefusalReason.admissionConflict) {
        // The service repeats an old message, and other people have said
        // something else before it by now.
        return left.forEach(_desk.markHandled);
      }
      _log.severe('A message was refused: ${refusal.reason.token}');
      await _giveUp(left);
    } on Error catch (error, stack) {
      _log.severe('A message was given up', error.runtimeType, stack);
      await _giveUp(left);
    } finally {
      downloads.dispose();
      if (identical(_downloads[key], downloads)) _downloads.remove(key);
    }
  }

  /// Trying again would fail again, and hold up everything behind [messages].
  Future<void> _giveUp(List<MessageReceived> messages) async {
    messages.forEach(_desk.markHandled);
    await _desk.tell(
      messages.last,
      _runtime.say('I cannot read this message.'),
    );
  }

  static bool _isPassing(RefusalReason reason) =>
      reason == RefusalReason.storageUnavailable ||
      reason == RefusalReason.runtimeDraining;

  /// Runs [work] after everything that arrived in [chat] before.
  void _inOrder(
    ChatRef chat,
    String problem,
    Future<void> Function() work, {
    required bool stopsDownloads,
  }) {
    final key = keyOf(chat);
    _batcher.flush(key);
    if (stopsDownloads) _downloads[key]?.cancel('stopped');
    _inBackground(problem, () => _guard.during(() => _chats.run(key, work)));
  }

  /// The event behind [work] is taken care of already, so a failure is only
  /// logged.
  void _inBackground(String problem, Future<void> Function() work) {
    late final Future<void> task;
    task = () async {
      try {
        await work();
      } on Object catch (error, stack) {
        _log.warning(
          '$_channel: $problem: ${error.runtimeType}',
          null,
          error is Error ? stack : null,
        );
      } finally {
        _tasks.remove(task);
      }
    }();
    _tasks.add(task);
  }
}
