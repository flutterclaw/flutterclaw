import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../wire/errors.dart';
import '../wire/hub.dart';
import '../wire/session_book.dart';
import 'attachments_input.dart';
import 'method_table.dart';

/// What a message asks for besides its text.
final class SendOptions {
  const SendOptions({
    this.model,
    this.effort,
    this.context,
    this.runsCommands = true,
    this.steers = false,
    this.interrupts = false,
    this.delivers = false,
  });

  /// Instead of those of the session, for this message only.
  final ModelRef? model;
  final ReasoningEffort? effort;

  /// For the model only.
  final String? context;

  /// Whether a line that starts with a slash is a command.
  final bool runsCommands;

  /// Hands the text to the running turn instead of waiting for its end.
  final bool steers;

  /// Stops the running turn first.
  final bool interrupts;

  /// Sends the answer to the messaging channel of the chat as well.
  final bool delivers;
}

/// What became of a message.
final class SendReceipt {
  const SendReceipt(this.answer, [this.admission]);

  final JsonMap answer;

  /// Null when the text never reached the agent as a prompt.
  final Admission? admission;
}

/// Accepts messages. The key a client gives a message is the id of its run and
/// makes sure that it is taken once, however often it is sent.
final class ChatSender {
  ChatSender(this._hub);

  final OpenClawHub _hub;

  /// Keys of messages that did not become prompts, oldest first, so that a
  /// repeated one is recognized.
  final Set<String> _handled = {};
  static const int _maxHandled = 200;

  ClawRuntime get _runtime => _hub.context.runtime;

  Future<SendReceipt> send(
    MethodCall call,
    SessionTarget target, {
    required String text,
    required String runId,
    List<IncomingFile> files = const [],
    SendOptions options = const SendOptions(),
  }) async {
    if (text.trim().isEmpty && files.isEmpty) {
      throw const OpenClawError.invalid('message or attachment required');
    }
    final by = call.principal;
    final repeated = SendReceipt({'runId': runId, 'status': 'in_flight'});
    final handledKey = '${by.id} ${target.key} $runId';
    if (_handled.contains(handledKey)) return repeated;
    final session = await _hub.relay.book.open(target, by: by);
    if (_runtime.prompts.findSubmission(
          sessionId: session.id,
          submissionId: runId,
          by: by,
        )
        case final known?) {
      return SendReceipt(repeated.answer, known);
    }

    void note() {
      _handled.add(handledKey);
      if (_handled.length > _maxHandled) _handled.remove(_handled.first);
    }

    if (options.steers && files.isEmpty && session.isRunning) {
      final receipt = await _runtime.prompts.steer(session.id, text, by: by);
      if (receipt.accepted) {
        note();
        return SendReceipt({'runId': runId, 'status': 'ok'});
      }
    }
    if (options.runsCommands && files.isEmpty && text.startsWith('/')) {
      note();
      try {
        final outcome = await _runtime.commands.run(
          session.id,
          text,
          by: by,
          requestId: runId,
        );
        switch (outcome) {
          case CommandReply(:final text) || CommandSession(:final text):
            call.afterwards(() => _hub.relay.reply(target.key, runId, text));
            return SendReceipt({'runId': runId, 'status': 'started'});
          case CommandPrompt(:final display, :final attachments):
            _handled.remove(handledKey);
            return await _submit(
              session,
              text: outcome.text,
              display: display ?? text,
              runId: runId,
              attachments: attachments,
              options: options,
              by: by,
            );
          case CommandUnknown():
            _handled.remove(handledKey);
        }
      } on Object {
        _handled.remove(handledKey);
        rethrow;
      }
    }
    return _submit(
      session,
      text: text,
      runId: runId,
      attachments: await storeAttachments(_runtime.media, files),
      options: options,
      by: by,
    );
  }

  Future<SendReceipt> _submit(
    SessionRecord session, {
    required String text,
    required String runId,
    required List<Attachment> attachments,
    required SendOptions options,
    required Principal by,
    String? display,
  }) async {
    final admission = await _runtime.prompts.submit(
      PromptSubmission(
        sessionId: session.id,
        submissionId: runId,
        text: text,
        displayText: display,
        attachments: attachments,
        context: options.context,
        model: options.model,
        effort: options.effort,
        interruptAdmissionId: options.interrupts
            ? _hub.relay.liveIn(session.id)?.admissionId
            : null,
        deliver: options.delivers ? _channelOf(session) : null,
      ),
      by: by,
    );
    _hub.relay.runs.accepted(admission);
    return SendReceipt({
      'runId': runId,
      'status': admission.wasDuplicate ? 'in_flight' : 'started',
    }, admission);
  }

  static DeliveryTarget? _channelOf(SessionRecord session) =>
      switch (session.chatId) {
        final chatId? => DeliveryTarget(
          channel: session.source,
          chatId: chatId,
          threadId: session.threadId,
        ),
        null => null,
      };
}
