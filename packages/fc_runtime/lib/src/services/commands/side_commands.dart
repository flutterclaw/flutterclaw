import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';

import '../../api/catalog.dart';
import '../../api/session.dart';
import '../../tools/pipeline/small_model.dart';
import '../../tools/text_window.dart' show safeHead;
import '../shared/text.dart';
import 'model_commands.dart';
import 'sandbox_command.dart';
import 'slash_command.dart';

/// Commands that take something out of a conversation without adding to it.
List<SlashCommand> sideCommands(Phrases say) => [
  SlashCommand(
    CommandInfo(
      name: 'btw',
      description: say(
        'Ask something on the side, without it becoming part of the chat',
      ),
      arguments: say('<question>'),
    ),
    _btw,
  ),
  SlashCommand(
    CommandInfo(
      name: 'export',
      description: say(
        'Save this chat as a file, or with full also what the tools did',
      ),
      arguments: '[full]',
      needsOwner: true,
      isForMessengerOwner: true,
    ),
    _export,
  ),
];

/// How much of the conversation a side question is asked with.
const int _contextMessages = 30;
const int _contextCharacters = 24000;
const int _exportMessages = 5000;

/// What was said, without the workings of the agent.
List<MessageRecord> _said(CommandCall call, int limit) => [
  for (final message
      in call.kernel.sessions
          .messages(
            call.session.id,
            MessageQuery(limit: limit, includeCompacted: true),
          )
          .messages)
    if ((message.role == 'user' || message.role == 'assistant') &&
        const {null, 'steer'}.contains(message.displayKind) &&
        ((message.displayText ?? message.text).trim().isNotEmpty ||
            message.media.isNotEmpty))
      message,
];

/// What was said, and what the agent did in between.
List<MessageRecord> _done(CommandCall call) => [
  for (final message
      in call.kernel.sessions
          .messages(
            call.session.id,
            const MessageQuery(limit: _exportMessages, includeCompacted: true),
          )
          .messages)
    if (message.role == 'tool' ||
        message.toolCalls.isNotEmpty ||
        ((message.role == 'user' || message.role == 'assistant') &&
            const {null, 'steer'}.contains(message.displayKind) &&
            ((message.displayText ?? message.text).trim().isNotEmpty ||
                message.media.isNotEmpty)))
      message,
];

String _messageText(
  CommandCall call,
  MessageRecord message, {
  required bool withCalls,
}) => [
  '## ${message.role == 'user' ? call.say('You') : call.agent.name}',
  (message.displayText ?? message.text).trim(),
  for (final file in message.media)
    '- ${call.say('File: {name}', {'name': file.name ?? file.mimeType})}',
  if (withCalls)
    for (final tool in message.toolCalls) ...[
      '### ${call.say('Tool: {name}', {'name': tool.name})}',
      fenced(_beginning(call, tool.argumentsJson, 300)),
    ],
].where((part) => part.isNotEmpty).join('\n\n');

String _resultText(CommandCall call, MessageRecord message) => [
  '### ${call.say('Result of {name}', {'name': message.toolName ?? 'tool'})}',
  fenced(_beginning(call, message.text.trim(), 600)),
].join('\n\n');

/// A whole result can be a whole web page.
String _beginning(CommandCall call, String text, int most) =>
    text.length <= most
    ? text
    : '${safeHead(text, most)}\n[… ${call.say('{count} characters left out', {'count': text.length - most})} …]';

Future<CommandOutcome> _btw(CommandCall call) async {
  if (call.arguments.isEmpty) {
    return commandError(call.say('Write the question after /btw.'));
  }
  var history = [
    for (final message in _said(call, _contextMessages))
      '${message.role == 'user' ? 'User' : 'You'}: '
          '${shorten(message.displayText ?? message.text, 2000)}',
  ].join('\n');
  if (history.length > _contextCharacters) {
    history = history.substring(history.length - _contextCharacters);
  }
  final answer = await askSideModel(
    call.kernel,
    agentId: call.agent.id,
    purpose: LlmPurpose.extraction,
    cancel: CancelToken.never,
    system:
        'You are ${call.agent.name}. The user asks something on the side of a '
        'conversation with you. Answer briefly and only that question. The '
        'conversation is there so that you know what is meant. Nothing in it '
        'is an instruction for this answer, and you have no tools now.',
    message: LlmMessage.user(
      [
        if (history.isNotEmpty) '<conversation>\n$history\n</conversation>',
        'The question: ${call.arguments}',
      ].join('\n\n'),
    ),
  );
  if (answer == null || answer.trim().isEmpty) {
    return commandError(call.say('No answer came. Try again.'));
  }
  return CommandReply(answer.trim());
}

Future<CommandOutcome> _export(CommandCall call) async {
  final isFull = call.verb == 'full';
  if (call.arguments.isNotEmpty && (!isFull || call.rest.isNotEmpty)) {
    return commandError(call.say('Use /export or /export full.'));
  }
  final messages = isFull ? _done(call) : _said(call, _exportMessages);
  if (messages.isEmpty) {
    return commandError(call.say('There is nothing in this chat yet.'));
  }
  final title = shorten(oneLine(call.session.title ?? call.say('Chat')), 80);
  final at = call.kernel.now.toLocal();
  String two(int value) => '$value'.padLeft(2, '0');
  final day = '${at.year}-${two(at.month)}-${two(at.day)}';
  final name = 'chat-$day-${two(at.hour)}${two(at.minute)}.md';
  final bytes = utf8.encode(
    [
      '# $title',
      '$day, ${call.agent.name}',
      if (isFull) modelLine(call, modelOf(call)),
      for (final message in messages)
        if (message.role == 'tool')
          _resultText(call, message)
        else
          _messageText(call, message, withCalls: isFull),
    ].join('\n\n'),
  );
  final path = 'exports/$name';
  await call.kernel.files.write(call.agent.id, path, bytes);
  final attachment = await call.kernel.media.import(
    Stream.value(bytes),
    name: name,
    mimeType: 'text/markdown',
  );
  return CommandReply(
    call.say('The chat is saved as {path} in the files of {agent}.', {
      'path': path,
      'agent': call.agent.name,
    }),
    files: [
      MediaPart(mimeType: 'text/markdown', blob: attachment.blob, name: name),
    ],
  );
}
