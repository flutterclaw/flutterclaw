import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart' show MediaPart;
import 'package:fc_runtime/fc_runtime.dart';

import '../adapter/channel_event.dart';
import 'chat_origin.dart';
import 'event_memory.dart';
import 'overheard.dart';
import 'prompt_facts.dart';
import 'quoted_files.dart';
import 'thread_context.dart';
import 'turn_watch.dart';

/// Hands accepted messages to the agent.
final class PromptDesk {
  PromptDesk(
    this._runtime, {
    required this.channel,
    required this.channelName,
    required this._memory,
    required this._origins,
    required this._watch,
    required this.overheard,
    required this._threads,
    required this._clock,
    required this._onAccepted,
  });

  final ClawRuntime _runtime;
  final String channel;
  final String channelName;
  final EventMemory _memory;
  final ChatOrigins _origins;
  final TurnWatch _watch;
  final Overheard overheard;
  final ThreadReader _threads;
  final Clock _clock;

  /// Hears of each message whose prompt is on disk.
  final void Function(DeliveryTarget target, String messageId) _onAccepted;

  /// Where an answer to [message] goes. In a group it quotes the message, so
  /// that everybody sees who is being answered.
  DeliveryTarget targetFor(MessageReceived message) => DeliveryTarget(
    channel: channel,
    chatId: message.chat.id,
    threadId: message.chat.threadId,
    replyTo: message.chat.kind == ChatKind.group
        ? message.messageId ?? message.id
        : null,
  );

  /// The conversation of the chat with [agent], which begins with [message] if
  /// there is none.
  Future<SessionRecord> sessionFor(
    MessageReceived message, {
    required AgentProfile agent,
    required Principal by,
  }) {
    final MessageReceived(:chat, :sender) = message;
    final key = sessionKeyOf(agent.id, channel, chat);
    return _runtime.sessions.ofKey(
      key,
      ifAbsent: NewSession(
        requestId: '$channel:${message.id}',
        agentId: agent.id,
        source: channel,
        key: key,
        chatId: chat.id,
        chatType: chatTypeOf(chat.kind),
        threadId: chat.threadId,
        contactName: chat.kind == ChatKind.group
            ? chat.title
            : sender.name ?? sender.handle,
      ),
      by: by,
    );
  }

  /// Submits [messages], which one person wrote in one chat, as one prompt.
  /// When this completes, the prompt is on disk.
  ///
  /// With [mayCorrect] the agent reads them before its next step if it works for
  /// this person here. See [PromptService.correct]. Not if they are late: a note
  /// cannot say so.
  ///
  /// [corrected] is what a message said that the only one of [messages] replaces.
  ///
  /// The messages are noted as parts of the prompt before that, so none of them
  /// can come back as a prompt of its own. The id names all of them: when the
  /// process ends in between and only some are repeated, the prompt made of
  /// those is a different one, and the rest does not pass for handled.
  ///
  /// [cancel] gives up before anything is noted, while a thread is read.
  Future<void> submit(
    List<MessageReceived> messages, {
    required AgentProfile agent,
    required Principal by,
    required String text,
    String? displayText,
    List<Attachment> attachments = const [],
    List<String> missingFiles = const [],
    Map<String, QuotedFileNotes> quotedFiles = const {},
    bool isWrittenToOwner = false,
    CancelToken? cancel,
    bool mayCorrect = false,
    String? corrected,
  }) async {
    final now = _clock.now();
    final last = messages.last;
    final isGroup = last.chat.kind == ChatKind.group;
    final target = targetFor(last);
    final forwarded = [for (final message in messages) ...message.forwarded];
    // A thread that begins with the message knows what was said in the channel,
    // and so does the next one.
    final opensThread =
        last.messageId != null && last.chat.threadId == last.messageId;
    final heard = !isGroup
        ? const <MessageReceived>[]
        : overheard.of(
            opensThread
                ? ChatRef(id: last.chat.id, kind: last.chat.kind)
                : last.chat,
          );
    await _watch.during(() async {
      final thread = !opensThread && _isFirst(messages, agent)
          ? await _threads.above(
              messages.first,
              channel: channel,
              cancel: cancel ?? CancelToken.never,
            )
          : null;
      final session = await sessionFor(last, agent: agent, by: by);
      final ref = PromptRef(
        sessionId: session.id,
        submissionId: messages.map((message) => message.id).join('+'),
      );
      for (final message in messages) {
        _memory.add(message.id, prompt: ref);
      }
      _origins.note(
        ChatOrigin(
          target: target,
          kind: last.chat.kind,
          sender: last.sender,
          isSpoken: attachments.any((file) => file.isVoiceNote),
        ),
        submissionId: ref.submissionId,
      );
      final prompt = PromptSubmission(
        sessionId: ref.sessionId,
        submissionId: ref.submissionId,
        text: text.trim().isNotEmpty
            ? text
            : forwarded.isNotEmpty
            ? '(No text of their own, only what they forwarded.)'
            : attachments.isEmpty
            ? '(No text, only files that could not be downloaded.)'
            : text,
        displayText:
            displayText ??
            (forwarded.isEmpty
                ? null
                : messages.map((message) => message.shownText).join('\n')),
        attachments: attachments,
        context: promptFacts(
          channelName: channelName,
          messages: messages,
          now: now,
          timeZone: _runtime.host.status.timeZone,
          quotedFiles: quotedFiles,
          forwarded: forwarded,
          thread: thread,
          overheard: [
            for (final message in heard)
              if (!(thread?.contains(message.messageId ?? message.id) ?? false))
                quoteOf(message),
          ],
          missingFiles: missingFiles,
          isWrittenToOwner: isWrittenToOwner,
          isFollowUp: messages.every((message) => message.isFollowUp),
          corrected: corrected,
        ),
        externalId: last.messageId ?? last.id,
        authorName: isGroup ? shortLabel(last.sender) : null,
        deliver: target,
      );
      if (mayCorrect &&
          !messages.any((message) => isLate(message, now)) &&
          await _runtime.prompts.correct(
            prompt,
            by: by,
            about: corrected == null ? null : correctionOf(corrected),
          )) {
        // A note leaves no prompt behind by which it could be found for ever.
        messages.forEach(markHandled);
      } else {
        await _runtime.prompts.submit(prompt, by: by);
      }
    });
    if (!opensThread) overheard.forget(last.chat, heard);
    if (last.messageId case final id?) _onAccepted(target, id);
  }

  /// Whether the conversation with [agent] begins with [messages]. It can be
  /// there without them when the process ended before they were on disk.
  bool _isFirst(List<MessageReceived> messages, AgentProfile agent) {
    final session = _runtime.sessions.findByKey(
      sessionKeyOf(agent.id, channel, messages.first.chat),
    );
    return session == null ||
        session.messageCount == 0 &&
            messages.any(
              (it) => _memory.promptOf(it.id)?.sessionId == session.id,
            );
  }

  /// Whether the prompt that [event] belongs to is on disk, or the event was
  /// handled in another way.
  bool isHandled(ChannelEvent event) {
    if (!_memory.contains(event.id)) return false;
    final prompt = _memory.promptOf(event.id);
    return prompt == null ||
        _runtime.prompts.hasTaken(
          sessionId: prompt.sessionId,
          submissionId: prompt.submissionId,
          by: Principal(
            id: '$channel:${event.sender.id}',
            surface: Surface.directMessage,
          ),
        );
  }

  /// Notes an event that does not become a prompt.
  void markHandled(ChannelEvent event) => _memory.add(event.id);

  /// Says in the chat of [message] what a command has to say about the
  /// conversation [sessionId].
  Future<void> reply(
    MessageReceived message,
    String text, {
    required String sessionId,
    List<MediaPart> files = const [],
  }) async {
    if (text.trim().isEmpty && files.isEmpty) return;
    await _runtime.deliveries.enqueue(
      OutgoingMessage(
        target: targetFor(message),
        text: text,
        media: files,
        onlyFor: files.isEmpty ? message.answeredOnlyFor : null,
      ),
      sessionId: sessionId,
    );
  }

  /// Says something in the chat of [message] as the app itself, of which no
  /// conversation has to know.
  Future<void> tell(MessageReceived message, String text) async {
    if (text.trim().isEmpty) return;
    await _runtime.deliveries.enqueue(
      OutgoingMessage(
        target: targetFor(message),
        text: text,
        isByApp: true,
        onlyFor: message.answeredOnlyFor,
      ),
    );
  }
}
