import 'package:fc_core/fc_core.dart';

import '../../api/catalog.dart';
import '../../api/channel.dart';
import '../../api/prompt.dart';
import '../../api/session.dart';
import '../delivery/owners_chat.dart';
import '../shared/text.dart';
import 'slash_command.dart';

/// Commands that start other conversations or move between them.
List<SlashCommand> conversationCommands(Phrases say) => [
  SlashCommand(
    CommandInfo(
      name: 'branch',
      description: say('Continue in a copy of this chat'),
      arguments: say('[title]'),
      aliases: ['fork'],
    ),
    _branch,
  ),
  SlashCommand(
    CommandInfo(
      name: 'goal',
      description: say('Work on something until it is achieved'),
      arguments: say('<goal>'),
    ),
    _goal,
  ),
  SlashCommand(
    CommandInfo(
      name: 'bg',
      description: say('Work on something in a separate chat'),
      arguments: say('<task>'),
      aliases: ['background'],
    ),
    _background,
  ),
  SlashCommand(
    CommandInfo(
      name: 'resume',
      description: say('Show earlier chats or open one'),
      arguments: say('[number | id | text]'),
      needsOwner: true,
    ),
    _resume,
  ),
  SlashCommand(
    CommandInfo(
      name: 'handoff',
      description: say('Continue this chat in a messenger'),
      arguments: say('<messenger>'),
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
    text: call.say('You are now in a copy of the chat.'),
  );
}

Future<CommandOutcome> _goal(CommandCall call) async {
  // Who knows Hermes writes these to ask for the state of a goal or to end it.
  if (call.arguments.isEmpty ||
      const {
        'status',
        'pause',
        'resume',
        'clear',
        'stop',
        'done',
      }.contains(call.arguments.toLowerCase())) {
    return commandError(call.say('Use /goal <goal>.'));
  }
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
  if (call.arguments.isEmpty) return commandError(call.say('Use /bg <task>.'));
  final id = randomHex(8);
  final session = await call.kernel.sessions.create(
    NewSession(
      requestId: 'command-$id',
      agentId: call.agent.id,
      source: SessionSource.ofChatBeside(call.session.source),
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
  return CommandReply(
    call.say('Working on it in the chat “{title}”.', {
      'title': session.title ?? session.id,
    }),
  );
}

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
          ? call.say('There are no other chats.')
          : [
              for (final (index, session) in recent.indexed)
                '${index + 1}. ${_nameOf(session)}',
              '',
              call.say('Open one with /resume <number>.'),
            ].join('\n'),
    );
  }
  final number = int.tryParse(call.arguments);
  if (number != null && number >= 1 && number <= recent.length) {
    return _open(call, recent[number - 1]);
  }
  final byId = call.kernel.sessions.find(call.arguments);
  if (byId != null) return _open(call, byId);
  final found = call.kernel.sessions
      .list(SessionQuery(agentId: call.agent.id, text: call.arguments))
      .sessions
      .where((session) => session.id != call.session.id)
      .toList();
  return switch (found) {
    [] => commandError(
      call.say('No chat matches “{text}”.', {'text': call.arguments}),
    ),
    [final only] => _open(call, only),
    _ => CommandReply(
      [
        call.say('Several chats match:'),
        for (final session in found.take(10))
          '${session.id}  ${_nameOf(session)}',
      ].join('\n'),
    ),
  };
}

String _nameOf(SessionRecord session) =>
    shorten(oneLine(session.title ?? session.preview), 80);

CommandSession _open(CommandCall call, SessionRecord session) => CommandSession(
  session.id,
  text: call.say('Continuing with “{title}”.', {'title': _nameOf(session)}),
);

/// Copies the end of the conversation to the owner's latest direct chat of a
/// channel, where it can be continued.
Future<CommandOutcome> _handoff(CommandCall call) async {
  final hub = call.kernel.channels;
  final channel = call.verb;
  if (channel.isEmpty) {
    return commandError(call.say('Use /handoff <messenger>.'));
  }
  if (hub == null || !hub.canSend(channel)) {
    return commandError(
      call.say('{messenger} is not connected.', {'messenger': channel}),
    );
  }
  final name =
      hub.channels.where((view) => view.id == channel).firstOrNull?.name ??
      channel;
  final chat = ownersChat(call.kernel, channel, agentId: call.agent.id);
  final target = chat == null ? null : chatOf(chat);
  if (chat == null || target == null) {
    return commandError(
      call.say(
        'You have no direct chat with the agent in {messenger} yet. Write to '
        'it there first.',
        {'messenger': name},
      ),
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
  if (messages.isEmpty) return commandError(call.say('This chat is empty.'));
  await call.kernel.sessions.append(chat.id, messages);
  final last = messages.last;
  await call.kernel.deliveries.enqueue(
    OutgoingMessage(
      target: target,
      text: [
        call.say('We can continue here: “{title}”', {
          'title': _nameOf(call.session),
        }),
        if (last.role == 'assistant') last.text,
      ].join('\n\n'),
    ),
    sessionId: chat.id,
  );
  return CommandReply(
    call.say('The chat continues in {messenger}.', {'messenger': name}),
  );
}
