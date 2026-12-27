import 'package:fc_core/fc_core.dart';

import '../../api/catalog.dart';
import '../../api/prompt.dart';
import '../../api/session.dart';
import '../shared/text.dart';
import 'slash_command.dart';

/// Commands that act on the conversation and its running turn.
const List<SlashCommand> sessionCommands = [
  SlashCommand(
    CommandInfo(
      name: 'new',
      description: 'Start a new conversation',
      arguments: '[title]',
      aliases: ['reset'],
    ),
    _new,
  ),
  SlashCommand(
    CommandInfo(name: 'retry', description: 'Ask the last message again'),
    _retry,
  ),
  SlashCommand(
    CommandInfo(
      name: 'undo',
      description: 'Take back your last message and the answer',
      arguments: '[count]',
    ),
    _undo,
  ),
  SlashCommand(
    CommandInfo(
      name: 'title',
      description: 'Show or change the title',
      arguments: '[title]',
    ),
    _title,
  ),
  SlashCommand(
    CommandInfo(
      name: 'compress',
      description: 'Summarize the older part to free up context',
      arguments: '[what to keep in mind | --preview]',
      aliases: ['compact'],
    ),
    _compress,
  ),
  SlashCommand(
    CommandInfo(name: 'stop', description: 'Stop the running answer'),
    _stop,
  ),
  SlashCommand(
    CommandInfo(
      name: 'steer',
      description: 'Give the running answer a hint without stopping it',
      arguments: '<text>',
      aliases: ['s'],
    ),
    _steer,
  ),
  SlashCommand(
    CommandInfo(
      name: 'queue',
      description: 'Queue a message, or manage the queue',
      arguments: '[<text> | list | rm <n> | clear | resume]',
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
  final String id;
  if (session.key == null) {
    final created = await call.kernel.sessions.create(
      NewSession(
        requestId: 'command-${randomHex(8)}',
        agentId: session.agentId,
        source: session.source,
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
  return CommandSession(id, text: 'Started a new conversation.');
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
  if (last == null) return commandError('There is no message to ask again.');
  await call.mutate(RewindSession(last.id));
  return CommandPrompt(
    last.text,
    display: last.displayText,
    notice: 'Asking again.',
    attachments: [
      for (final (index, file) in last.media.indexed)
        Attachment(
          id: 'message:${last.id}:$index',
          name: file.name ?? 'file',
          mimeType: file.mimeType,
          blob: file.blob,
        ),
    ],
  );
}

Future<CommandOutcome> _undo(CommandCall call) async {
  final count = call.arguments.isEmpty ? 1 : int.tryParse(call.arguments);
  if (count == null || count < 1) {
    return commandError('Use /undo or /undo followed by a number.');
  }
  final messages = _userMessages(call);
  if (messages.length < count) {
    return commandError(
      messages.isEmpty
          ? 'There is nothing to take back.'
          : 'Only ${messages.length} messages can be taken back.',
    );
  }
  final target = messages[count - 1];
  await call.mutate(RewindSession(target.id));
  return CommandReply(
    'Took back ${count == 1 ? 'your last message' : '$count messages'}. The '
    'conversation continues before: "${shorten(oneLine(target.text), 80)}"',
  );
}

Future<CommandOutcome> _title(CommandCall call) async {
  if (call.arguments.isEmpty) {
    return CommandReply(
      call.session.title ?? 'This conversation has no title.',
    );
  }
  final title = shorten(oneLine(call.arguments), 100);
  await call.mutate(ChangeListing(title: title));
  return CommandReply('Title: $title');
}

Future<CommandOutcome> _compress(CommandCall call) async {
  final isPreview = const {'--preview', '--dry-run'}.contains(call.verb);
  final receipt = await call.mutate(
    CompactSession(
      focus: isPreview || call.arguments.isEmpty ? null : call.arguments,
      previewOnly: isPreview,
    ),
  );
  final removed = receipt.removedMessages ?? 0;
  final text = switch (receipt.status) {
    MutationStatus.noop => 'There is nothing to summarize yet.',
    MutationStatus.preview => '$removed messages would be summarized.',
    MutationStatus.confirmationRequired =>
      receipt.confirmMessage ?? 'This needs a confirmation in the app.',
    MutationStatus.applied => 'Summarized $removed messages.',
  };
  final target = receipt.targetSessionId;
  return target == null || target == call.session.id
      ? CommandReply(text)
      : CommandSession(target, text: text);
}

Future<CommandOutcome> _stop(CommandCall call) async {
  final snapshot = call.kernel.sessions.snapshot(
    call.session.id,
    messageLimit: 0,
  );
  if (!call.session.isRunning && snapshot.live == null) {
    return const CommandReply('Nothing is running.');
  }
  await call.kernel.prompts.interrupt(call.session.id);
  final waiting = snapshot.pending
      .where((admission) => admission.status == AdmissionStatus.queued)
      .length;
  return CommandReply(
    waiting == 0
        ? 'Stopped.'
        : 'Stopped. $waiting queued messages wait for /queue resume.',
  );
}

Future<CommandOutcome> _steer(CommandCall call) async {
  if (call.arguments.isEmpty) return commandError('Use /steer <text>.');
  final receipt = await call.kernel.prompts.steer(
    call.session.id,
    call.arguments,
    by: call.by,
  );
  return receipt.accepted
      ? const CommandReply('The hint is read after the current step.')
      : CommandPrompt(
          call.arguments,
          notice: 'Nothing is running, so this is a new message.',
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
            ? 'The queue is empty.'
            : [
                for (final (index, admission) in queued.indexed)
                  '${index + 1}. ${shorten(oneLine(admission.text), 100)}',
              ].join('\n'),
      );
    case 'clear' when call.rest.isEmpty:
      for (final admission in queued) {
        await call.kernel.prompts.cancel(admission.id);
      }
      return CommandReply('Removed ${queued.length} queued messages.');
    case 'resume' when call.rest.isEmpty:
      await call.kernel.prompts.resumeQueue(call.session.id);
      return const CommandReply('The queue continues.');
    case 'rm' when int.tryParse(call.rest) != null:
      final index = int.parse(call.rest) - 1;
      if (index < 0 || index >= queued.length) {
        return commandError('There is no message number ${call.rest}.');
      }
      await call.kernel.prompts.cancel(queued[index].id);
      return const CommandReply('Removed.');
    default:
      return CommandPrompt(
        call.arguments,
        notice: call.session.isRunning ? 'Queued.' : null,
      );
  }
}
