import 'package:fc_core/fc_core.dart';

import '../../api/catalog.dart';
import '../../api/channel.dart';
import '../../api/prompt.dart';
import '../../api/session.dart';
import '../shared/text.dart';
import 'slash_command.dart';

/// Commands that start other conversations or move between them.
const List<SlashCommand> conversationCommands = [
  SlashCommand(
    CommandInfo(
      name: 'branch',
      description: 'Continue in a copy of this conversation',
      arguments: '[title]',
      aliases: ['fork'],
    ),
    _branch,
  ),
  SlashCommand(
    CommandInfo(
      name: 'goal',
      description: 'Work on something until it is achieved',
      arguments: '<goal>',
    ),
    _goal,
  ),
  SlashCommand(
    CommandInfo(
      name: 'bg',
      description: 'Work on something in a separate conversation',
      arguments: '<task>',
      aliases: ['background'],
    ),
    _background,
  ),
  SlashCommand(
    CommandInfo(
      name: 'resume',
      description: 'List earlier conversations or open one',
      arguments: '[number | id | text]',
      needsOwner: true,
    ),
    _resume,
  ),
  SlashCommand(
    CommandInfo(
      name: 'handoff',
      description: 'Continue this conversation in a chat app',
      arguments: '<channel>',
      needsOwner: true,
    ),
    _handoff,
  ),
];

Future<CommandOutcome> _branch(CommandCall call) async {
  final receipt = await call.mutate(
    BranchSession(
      title: call.arguments.isEmpty ? null : shorten(call.arguments, 100),
    ),
  );
  return CommandSession(
    receipt.targetSessionId ?? call.session.id,
    text: 'You are now in a copy of the conversation.',
  );
}

Future<CommandOutcome> _goal(CommandCall call) async {
  if (call.arguments.isEmpty) return commandError('Use /goal <goal>.');
  return CommandPrompt(
    'Goal: ${call.arguments}\n\n'
    'Work on this until it is achieved. First write down as todos how you will '
    'know that it is done. Then work through them and check each result with '
    'your tools. Stop before that only when you need a decision from me or '
    'cannot go on, and say exactly what is missing.',
    display: '/goal ${call.arguments}',
  );
}

Future<CommandOutcome> _background(CommandCall call) async {
  if (call.arguments.isEmpty) return commandError('Use /bg <task>.');
  final id = randomHex(8);
  final session = await call.kernel.sessions.create(
    NewSession(
      requestId: 'command-$id',
      agentId: call.agent.id,
      source: call.session.source,
      title: shorten(oneLine(call.arguments), 60),
      model: call.session.model,
      effort: call.session.effort,
      workspace: call.session.workspace,
      projectId: call.session.projectId,
    ),
    by: call.by,
  );
  await call.kernel.prompts.submit(
    PromptSubmission(
      sessionId: session.id,
      submissionId: 'command-$id',
      text: call.arguments,
      deliver: chatOf(call.session),
    ),
    by: call.by,
  );
  return CommandReply('Working on it in "${session.title ?? session.id}".');
}

/// The chat of a session that belongs to a channel.
DeliveryTarget? chatOf(SessionRecord session) => session.chatId == null
    ? null
    : DeliveryTarget(
        channel: session.source,
        chatId: session.chatId!,
        threadId: session.threadId,
      );

Future<CommandOutcome> _resume(CommandCall call) async {
  final recent = call.kernel.sessions
      .list(
        SessionQuery(
          agentId: call.agent.id,
          excludeSources: const {SessionSource.cron, SessionSource.subagent},
          minMessages: 1,
          limit: 10,
        ),
      )
      .sessions
      .where((session) => session.id != call.session.id)
      .toList();
  if (call.arguments.isEmpty) {
    return CommandReply(
      recent.isEmpty
          ? 'There are no other conversations.'
          : [
              for (final (index, session) in recent.indexed)
                '${index + 1}. ${_nameOf(session)}',
              '',
              'Open one with /resume <number>.',
            ].join('\n'),
    );
  }
  final number = int.tryParse(call.arguments);
  if (number != null && number >= 1 && number <= recent.length) {
    return _open(recent[number - 1]);
  }
  final byId = call.kernel.sessions.find(call.arguments);
  if (byId != null) return _open(byId);
  final found = call.kernel.sessions
      .list(SessionQuery(agentId: call.agent.id, text: call.arguments))
      .sessions
      .where((session) => session.id != call.session.id)
      .toList();
  return switch (found) {
    [] => commandError('No conversation matches "${call.arguments}".'),
    [final only] => _open(only),
    _ => CommandReply(
      [
        'Several conversations match:',
        for (final session in found.take(10))
          '${session.id}  ${_nameOf(session)}',
      ].join('\n'),
    ),
  };
}

String _nameOf(SessionRecord session) =>
    shorten(oneLine(session.title ?? session.preview), 80);

CommandSession _open(SessionRecord session) =>
    CommandSession(session.id, text: 'Continuing "${_nameOf(session)}".');

/// Copies the end of the conversation to the owner's latest direct chat of a
/// channel, where it can be continued.
Future<CommandOutcome> _handoff(CommandCall call) async {
  final hub = call.kernel.channels;
  final channel = call.verb;
  if (channel.isEmpty) return commandError('Use /handoff <channel>.');
  if (hub == null || !hub.canSend(channel)) {
    return commandError('The channel "$channel" is not connected.');
  }
  final chat = call.kernel.sessions
      .list(SessionQuery(agentId: call.agent.id, sources: {channel}, limit: 20))
      .sessions
      .where((session) => session.chatType == 'dm' && session.key != null)
      .firstOrNull;
  final target = chat == null ? null : chatOf(chat);
  if (chat == null || target == null) {
    return commandError(
      'There is no direct chat on $channel yet. Write to the assistant there '
      'first.',
    );
  }
  final messages = [
    for (final message
        in call.kernel.sessions
            .messages(call.session.id, const MessageQuery(limit: 60))
            .messages)
      if (const {'user', 'assistant'}.contains(message.role) &&
          message.displayKind == null &&
          message.text.trim().isNotEmpty)
        MessageRecord(
          id: 0,
          sessionId: chat.id,
          role: message.role,
          text: message.text,
          at: message.at,
        ),
  ];
  if (messages.isEmpty) return commandError('This conversation is empty.');
  await call.kernel.sessions.append(chat.id, messages);
  final last = messages.last;
  await call.kernel.deliveries.enqueue(
    OutgoingMessage(
      target: target,
      text: [
        'We can continue here: "${_nameOf(call.session)}".',
        if (last.role == 'assistant') last.text,
      ].join('\n\n'),
    ),
    sessionId: chat.id,
  );
  return CommandReply('The conversation continues on $channel.');
}
