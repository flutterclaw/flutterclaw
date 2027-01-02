import 'package:fc_core/fc_core.dart';

import '../../api/catalog.dart';
import '../../api/model_trouble.dart';
import '../../api/prompt.dart';
import '../../api/session.dart';
import '../shared/text.dart';
import 'slash_command.dart';

/// Commands that act on the conversation and its running turn.
List<SlashCommand> sessionCommands(Phrases say) => [
  SlashCommand(
    CommandInfo(
      name: 'new',
      description: say('Start a new chat'),
      arguments: say('[title]'),
      aliases: ['reset'],
      isForOwnerInGroup: true,
    ),
    _new,
  ),
  SlashCommand(
    CommandInfo(
      name: 'retry',
      description: say('Get another answer to your last message'),
    ),
    _retry,
  ),
  SlashCommand(
    CommandInfo(
      name: 'undo',
      description: say('Take back your last message and the answer'),
      arguments: say('[count]'),
      aliases: ['rewind'],
    ),
    _undo,
  ),
  SlashCommand(
    CommandInfo(
      name: 'title',
      description: say('Show or change the title'),
      arguments: say('[title]'),
    ),
    _title,
  ),
  SlashCommand(
    CommandInfo(
      name: 'compress',
      description: say(
        'Summarize the older messages to make room for new ones',
      ),
      arguments: say('[what to keep in mind | --preview]'),
      aliases: ['compact'],
      isForOwnerInGroup: true,
    ),
    _compress,
  ),
  SlashCommand(
    CommandInfo(
      name: 'stop',
      description: say('Stop the answer'),
      isForOwnerInGroup: true,
    ),
    _stop,
  ),
  SlashCommand(
    CommandInfo(
      name: 'steer',
      description: say(
        'Tell the agent something while it answers, without stopping it',
      ),
      arguments: say('<text>'),
      aliases: ['s'],
    ),
    _steer,
  ),
  SlashCommand(
    CommandInfo(
      name: 'queue',
      description: say('Queue a message, or manage the queue'),
      arguments: say('[<text> | list | rm <n> | clear | resume]'),
      aliases: ['q'],
    ),
    _queue,
  ),
];

Future<CommandOutcome> _new(CommandCall call) async {
  final session = call.session;
  final title = call.arguments.isEmpty ? null : shorten(call.arguments, 100);
  if (session.isRunning) {
    await call.kernel.prompts.interrupt(session.id);
  }
  // What was begun for the old chat has no place in the new one.
  await call.kernel.prompts.stopHelpers(session.id);
  final String id;
  if (session.key == null) {
    final created = await call.kernel.sessions.create(
      NewSession(
        requestId: 'command-${randomHex(8)}',
        agentId: session.agentId,
        source: SessionSource.ofChatBeside(session.source),
        title: title,
        workspace: session.workspace,
        projectId: session.projectId,
      ),
      by: call.by,
    );
    id = created.id;
  } else {
    // The interruption changed the session, so what was read before is old.
    final fresh = call.kernel.sessions.find(session.id) ?? session;
    final receipt = await call.kernel.sessions.mutate(
      SessionMutation(
        sessionId: fresh.id,
        requestId: 'command-${randomHex(8)}',
        change: const ResetSession(),
        expectedRevision: fresh.revision,
        expectedGeneration: fresh.generation,
      ),
      by: call.by,
    );
    id = receipt.targetSessionId ?? session.id;
    if (title != null) {
      await call.kernel.sessions.mutate(
        SessionMutation(
          sessionId: id,
          requestId: 'command-${randomHex(8)}',
          change: ChangeListing(title: title),
        ),
        by: call.by,
      );
    }
  }
  return CommandSession(id, text: call.say('Started a new chat.'));
}

/// The messages the user wrote, newest first.
List<MessageRecord> _userMessages(CommandCall call) => call.kernel.sessions
    .messages(
      call.session.id,
      const MessageQuery(limit: 500, includeCompacted: false),
    )
    .messages
    .reversed
    .where((message) => message.role == 'user' && message.displayKind == null)
    .toList();

Future<CommandOutcome> _retry(CommandCall call) async {
  final last = _userMessages(call).firstOrNull;
  if (last == null) {
    return commandError(call.say('There is no message to answer again.'));
  }
  await call.mutate(RewindSession(last.id));
  return CommandPrompt(
    last.text,
    display: last.displayText,
    notice: call.say('Answering again.'),
    attachments: [
      for (final (index, file) in last.media.indexed)
        Attachment(
          id: 'message:${last.id}:$index',
          name: file.name ?? 'file',
          mimeType: file.mimeType,
          blob: file.blob,
          isVoiceNote: file.isVoiceNote,
          // It is in the text already.
          transcript: file.transcript,
        ),
    ],
  );
}

Future<CommandOutcome> _undo(CommandCall call) async {
  final count = call.arguments.isEmpty ? 1 : int.tryParse(call.arguments);
  if (count == null || count < 1) {
    return commandError(call.say('Use /undo or /undo followed by a number.'));
  }
  final messages = _userMessages(call);
  if (messages.length < count) {
    return commandError(
      messages.isEmpty
          ? call.say('There is nothing to take back.')
          : call.say('Messages that can be taken back: {count}', {
              'count': messages.length,
            }),
    );
  }
  final target = messages[count - 1];
  await call.mutate(RewindSession(target.id));
  return CommandReply(
    [
      count == 1
          ? call.say('Your last message is taken back.')
          : call.say('Messages taken back: {count}', {'count': count}),
      call.say(
        'The chat is back to where it was before this message: “{text}”',
        {'text': shorten(oneLine(target.text), 80)},
      ),
    ].join('\n'),
  );
}

Future<CommandOutcome> _title(CommandCall call) async {
  if (call.arguments.isEmpty) {
    return CommandReply(
      call.session.title ?? call.say('This chat has no title.'),
    );
  }
  final title = shorten(oneLine(call.arguments), 100);
  await call.mutate(ChangeListing(title: title));
  return CommandReply(call.say('Title: {title}', {'title': title}));
}

Future<CommandOutcome> _compress(CommandCall call) async {
  final isPreview = const {'--preview', '--dry-run'}.contains(call.verb);
  final receipt = await call.mutate(
    CompactSession(
      focus: isPreview || call.arguments.isEmpty ? null : call.arguments,
      previewOnly: isPreview,
    ),
  );
  if (receipt.failure case final failure?) {
    return commandError(summaryTrouble(failure, call.say));
  }
  final removed = receipt.removedMessages ?? 0;
  final text = switch (receipt.status) {
    MutationStatus.noop => call.say('There is nothing to summarize yet.'),
    MutationStatus.preview => call.say(
      'Messages that would be summarized: {count}',
      {'count': removed},
    ),
    MutationStatus.confirmationRequired =>
      receipt.confirmMessage ??
          call.say('This needs a confirmation in the app.'),
    MutationStatus.applied || MutationStatus.deferred => call.say(
      'Messages summarized: {count}',
      {'count': removed},
    ),
  };
  final target = receipt.targetSessionId;
  return target == null || target == call.session.id
      ? CommandReply(text)
      : CommandSession(target, text: text);
}

Future<CommandOutcome> _stop(CommandCall call) async {
  final id = call.session.id;
  SessionSnapshot look() => call.kernel.sessions.snapshot(id, messageLimit: 0);
  final foreground = call.kernel.foreground;
  final own = [
    for (final command in foreground.inSession(id))
      if (command.isOfUser) command,
  ];
  for (final command in own) {
    foreground.stop(command.id);
  }
  final isRunning = call.session.isRunning || look().live != null;
  if (isRunning) await call.kernel.prompts.interrupt(id);
  // They work on when the turn that started them is over.
  final hadHelpers = await call.kernel.prompts.stopHelpers(id);
  if (!isRunning) {
    return CommandReply(
      own.isEmpty && !hadHelpers
          ? call.say('Nothing is running.')
          : call.say('Stopped.'),
    );
  }
  final waiting = look().pending
      .where((admission) => admission.status == AdmissionStatus.queued)
      .length;
  return CommandReply(
    waiting == 0
        ? call.say('Stopped.')
        : joinSentences([
            call.say('Stopped.'),
            call.say('In the queue: {count}. Continue with /queue resume.', {
              'count': waiting,
            }),
          ]),
  );
}

Future<CommandOutcome> _steer(CommandCall call) async {
  if (call.arguments.isEmpty) {
    return commandError(call.say('Use /steer <text>.'));
  }
  final receipt = await call.kernel.prompts.steer(
    call.session.id,
    call.arguments,
    by: call.by,
  );
  return receipt.accepted
      ? CommandReply(call.say('The agent reads it after the current step.'))
      : CommandPrompt(
          call.arguments,
          notice: call.say('Nothing is running, so this is a new message.'),
        );
}

Future<CommandOutcome> _queue(CommandCall call) async {
  final queued = [
    for (final admission
        in call.kernel.sessions
            .snapshot(call.session.id, messageLimit: 0)
            .pending)
      if (admission.status == AdmissionStatus.queued) admission,
  ];
  switch (call.verb) {
    case '' || 'list' when call.rest.isEmpty:
      return CommandReply(
        queued.isEmpty
            ? call.say('The queue is empty.')
            : [
                for (final (index, admission) in queued.indexed)
                  '${index + 1}. ${shorten(oneLine(admission.text), 100)}',
              ].join('\n'),
      );
    case 'clear' when call.rest.isEmpty:
      for (final admission in queued) {
        await call.kernel.prompts.cancel(admission.id);
      }
      return CommandReply(
        call.say('Removed from the queue: {count}', {'count': queued.length}),
      );
    case 'resume' when call.rest.isEmpty:
      await call.kernel.prompts.resumeQueue(call.session.id);
      return CommandReply(call.say('The queue continues.'));
    case 'rm' when int.tryParse(call.rest) != null:
      final index = int.parse(call.rest) - 1;
      if (index < 0 || index >= queued.length) {
        return commandError(
          call.say('There is no message number {number}.', {
            'number': call.rest,
          }),
        );
      }
      await call.kernel.prompts.cancel(queued[index].id);
      return CommandReply(call.say('Removed.'));
    default:
      return CommandPrompt(
        call.arguments,
        notice: call.session.isRunning ? call.say('Added to the queue.') : null,
      );
  }
}
