import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../adapter/channel_event.dart';
import 'chat_origin.dart';
import 'prompt_desk.dart';
import 'questions.dart';
import 'thread_talks.dart';

final Logger _log = Logger('fc.channels.commands');

/// Runs the lines of a chat that start with a slash.
final class ChatCommands {
  const ChatCommands(this._runtime, this._desk, this._questions, this._talks);

  final ClawRuntime _runtime;
  final PromptDesk _desk;
  final Questions _questions;
  final ThreadTalks _talks;

  static final RegExp _line = RegExp(
    r'^/([\p{L}\d][\p{L}\d_.:-]*)(?:@\w+)?(?:\s|$)',
    unicode: true,
  );

  /// The name of the command [text] starts with, or null when it is something
  /// else, such as the path `/etc/hosts`.
  static String? nameIn(String text) =>
      _line.firstMatch(text.trim())?[1]?.toLowerCase().replaceAll('_', '-');

  /// A command cannot take files, so a photo with a slash below it is a
  /// message.
  static bool isCommand(MessageReceived message) =>
      message.files.isEmpty && nameIn(message.text) != null;

  /// Whether running the command of [message] could change something, so that it
  /// must not run twice.
  bool hasEffects(
    MessageReceived message, {
    required AgentProfile agent,
    required Principal by,
  }) {
    final name = nameIn(message.text);
    if (name == null) return false;
    if (_isOwn(name, by)) return true;
    return _runtime.commands
        .commandsFor(by, agentId: agent.id)
        .any((info) => info.name == name || info.aliases.contains(name));
  }

  static bool _isOwn(String name, Principal by) => switch (name) {
    'stop' => true,
    'start' => by.surface == Surface.directMessage,
    'approve' || 'deny' => by.canApprove,
    _ => false,
  };

  /// Runs the command of [message]. False when there is no such command, and
  /// the message is an ordinary one.
  Future<bool> run(
    MessageReceived message, {
    required AgentProfile agent,
    required Principal by,
  }) async {
    final name = nameIn(message.text);
    if (name == null) return false;
    if (_isOwn(name, by)) {
      final reply = await _runOwn(name, message, agent: agent, by: by);
      if (reply != null) {
        await _desk.tell(message, reply);
        return true;
      }
    }
    final session = await _desk.sessionFor(message, agent: agent, by: by);
    final outcome = await _runtime.commands.run(
      session.id,
      message.text.trim(),
      by: by,
      requestId: message.id,
    );
    switch (outcome) {
      case CommandReply(:final text, :final files):
        await _desk.reply(message, text, sessionId: session.id, files: files);
      case CommandPrompt(:final text, :final notice):
        if (notice != null) {
          await _desk.reply(message, notice, sessionId: session.id);
        }
        await _desk.submit(
          [message],
          agent: agent,
          by: by,
          text: text,
          displayText: outcome.display,
          attachments: outcome.attachments,
        );
      case CommandSession(:final sessionId, :final text):
        await _desk.tell(
          message,
          _isSessionOfChat(session, sessionId)
              ? text
              : _runtime.say(
                  'The new chat is in the app. This one continues as before.',
                ),
        );
      case CommandUnknown():
        return false;
    }
    return true;
  }

  /// A copy of a conversation has no chat of its own, so the next message here
  /// would not reach it.
  bool _isSessionOfChat(SessionRecord before, String sessionId) {
    final sessions = _runtime.sessions;
    final current = before.key == null
        ? null
        : sessions.findByKey(before.key!)?.id;
    return current == sessionId || current == sessions.resolve(sessionId);
  }

  /// The commands the runtime does not know. Null leaves the line to it.
  Future<String?> _runOwn(
    String name,
    MessageReceived message, {
    required AgentProfile agent,
    required Principal by,
  }) async {
    switch (name) {
      // In a direct chat the runtime answers, and says what waits.
      case 'stop' when by.surface == Surface.group:
        var isStopped = false;
        for (final chat in [message.chat, ..._below(message, agent: agent)]) {
          isStopped |= await stop(chat, agent: agent);
          isStopped |= await _stopHelpers(chat, agent: agent);
        }
        return isStopped
            ? _runtime.say('Stopped.')
            : _runtime.say('Nothing is running.');
      case 'start':
        return _runtime.say(
          'Hello, I am {name}. Write to me here and I will answer. '
          '/help shows what else I can do.',
          {'name': agent.name},
        );
      case 'approve':
        final words = _wordsBehind(message);
        return _questions.approvals.decide(
          message,
          channel: _desk.channel,
          choice: words.contains('always')
              ? ApprovalChoice.always
              : words.contains('session')
              ? ApprovalChoice.session
              : ApprovalChoice.once,
          number: _numberIn(words),
          code: words.where(RegExp(r'^\d{3,}$').hasMatch).firstOrNull,
          by: by,
        );
      case 'deny':
        return _questions.approvals.decide(
          message,
          channel: _desk.channel,
          choice: ApprovalChoice.deny,
          number: _numberIn(_wordsBehind(message)),
          by: by,
        );
      default:
        return null;
    }
  }

  static Set<String> _wordsBehind(MessageReceived command) =>
      command.text.trim().toLowerCase().split(RegExp(r'\s+')).skip(1).toSet();

  /// A place in the list of what waits. The code of a question has four digits.
  static int? _numberIn(Set<String> words) => int.tryParse(
    words.where(RegExp(r'^\d{1,2}$').hasMatch).firstOrNull ?? '',
  );

  /// The threads below the chat of [message] in which the agent works for its
  /// sender.
  List<ChatRef> _below(
    MessageReceived message, {
    required AgentProfile agent,
  }) => [
    for (final session in _runtime.sessions.active)
      if (session.agentId == agent.id &&
          session.source == _desk.channel &&
          session.chatId == message.chat.id &&
          _talks.isBelow(message.chat, session.threadId, message.sender))
        ChatRef(
          id: message.chat.id,
          kind: message.chat.kind,
          threadId: session.threadId,
        ),
  ];

  /// Ends all work for [chat], also on what waits: the owner has answered there.
  Future<void> drop(ChatRef chat, {required AgentProfile agent}) async {
    final session = _runtime.sessions.findByKey(
      sessionKeyOf(agent.id, _desk.channel, chat),
    );
    if (session == null) return;
    await _cancelWaiting(session.id);
    if (!await stop(chat, agent: agent, holdQueue: true)) return;
    try {
      // What the turn had not read yet waits by now.
      await _cancelWaiting(session.id);
    } finally {
      await _runtime.prompts.resumeQueue(session.id);
    }
  }

  Future<void> _cancelWaiting(String sessionId) async {
    final waiting = _runtime.sessions
        .snapshot(sessionId, messageLimit: 0)
        .pending
        .where((admission) => admission.status == AdmissionStatus.queued);
    for (final admission in waiting) {
      try {
        await _runtime.prompts.cancel(admission.id);
      } on RuntimeRefusal catch (refusal) {
        _log.info('A message is answered already: ${refusal.reason.token}');
      }
    }
  }

  Future<bool> _stopHelpers(ChatRef chat, {required AgentProfile agent}) async {
    final session = _runtime.sessions.findByKey(
      sessionKeyOf(agent.id, _desk.channel, chat),
    );
    return session != null && await _runtime.prompts.stopHelpers(session.id);
  }

  /// Ends what the owner runs with `/sh`, whose answer the chat waits for:
  /// `/stop` would otherwise have to wait for it too. False when there is
  /// nothing of the kind, or when the agent works as well.
  bool stopOwnCommand(
    MessageReceived message, {
    required AgentProfile agent,
    required Principal by,
  }) {
    if (!by.canApprove) return false;
    final session = _runtime.sessions.findByKey(
      sessionKeyOf(agent.id, _desk.channel, message.chat),
    );
    if (session == null) return false;
    final own = [
      for (final command in _runtime.foreground.inSession(session.id))
        if (command.isOfUser) command,
    ];
    for (final command in own) {
      _runtime.foreground.stop(command.id);
    }
    return own.isNotEmpty && !session.isRunning;
  }

  /// Whether the turn that runs in the chat of [message] answers [by].
  bool isWorkingFor(
    MessageReceived message, {
    required AgentProfile agent,
    required Principal by,
  }) {
    final session = _runtime.sessions.findByKey(
      sessionKeyOf(agent.id, _desk.channel, message.chat),
    );
    return session != null &&
        session.isRunning &&
        _runtime.sessions
            .snapshot(session.id, messageLimit: 0)
            .pending
            .any(
              (admission) =>
                  admission.status == AdmissionStatus.started &&
                  admission.principalId == by.id,
            );
  }

  /// Interrupts the turn that runs for [chat]. Messages that wait are answered
  /// next, unless [holdQueue]: other people may have written them. False when
  /// nothing runs.
  Future<bool> stop(
    ChatRef chat, {
    required AgentProfile agent,
    bool holdQueue = false,
  }) async {
    final session = _runtime.sessions.findByKey(
      sessionKeyOf(agent.id, _desk.channel, chat),
    );
    if (session == null || !session.isRunning) return false;
    try {
      await _runtime.prompts.interrupt(session.id, holdQueue: holdQueue);
    } on RuntimeRefusal catch (refusal) {
      _log.info('Nothing was stopped: ${refusal.reason.token}');
      return false;
    }
    return true;
  }
}
