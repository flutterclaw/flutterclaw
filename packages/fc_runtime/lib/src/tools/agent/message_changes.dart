import 'package:fc_core/fc_core.dart';

import '../../api/catalog.dart';
import '../../api/channel.dart';
import '../../api/message_change.dart';
import '../../api/principal.dart';
import '../../api/prompt.dart';
import '../../api/session.dart';
import '../../api/tool.dart';
import '../../kernel/kernel.dart';
import '../../services/delivery/owners_chat.dart';
import '../text_window.dart';
import '../tool_failure.dart';
import 'chat_messages.dart';
import 'message_targets.dart';

/// The actions of `send_message` that change something about a message which is
/// in a chat already.
final class MessageChanges {
  MessageChanges(this._kernel) : _messages = ChatMessages(_kernel);

  /// How long the agent waits to hear whether it worked.
  static const Duration _patience = Duration(seconds: 20);

  /// Longer than the name of any emoji of a workspace.
  static const int _maxSign = 100;

  final Kernel _kernel;
  final ChatMessages _messages;

  /// Which of them a call is, or null when it is another action.
  static MessageAct? actOf(JsonMap arguments) =>
      MessageAct.values.asNameMap()[arguments.str('action')];

  /// The message that [arguments] name, without looking at who asks. Null when
  /// they name none that exists.
  NamedMessage? named(JsonMap arguments) {
    final id = arguments.text('message_id');
    if (id == null) return null;
    try {
      return _messages.find(id);
    } on ToolFailure {
      // Running the tool explains what is wrong with it.
      return null;
    }
  }

  ToolActionSummary describe(MessageAct act, JsonMap arguments, Phrases say) {
    final message = named(arguments);
    final name = message?.chat.label;
    final old = message == null
        ? arguments.text('message_id') ??
              say('the message that is being answered')
        : oneLine(message.text, 500);
    final sign = _signIn(arguments);
    final text = arguments.str('message') ?? '';
    final content = switch (act) {
      MessageAct.react when sign.isEmpty => say(
        'Take the reaction away from: {text}',
        {'text': old},
      ),
      MessageAct.react => say('React with {sign} to: {text}', {
        'sign': oneLine(sign, _maxSign),
        'text': old,
      }),
      MessageAct.edit => [
        say('Message until now: {text}', {'text': old}),
        say('New text: {text}', {
          'text': movedIn(text, maxLength: 6000, say: say),
        }),
      ].join('\n'),
      MessageAct.delete => say('Delete for everybody: {text}', {'text': old}),
    };
    return ToolActionSummary(
      action: [
        if (name != null) say('To: {name}', {'name': name}),
        content,
      ].join('\n'),
      explanation: switch (act) {
        MessageAct.react => say('Changes a reaction to a message.'),
        MessageAct.edit => say('Corrects a message that the agent sent.'),
        MessageAct.delete => say('Deletes a message that the agent sent.'),
      },
      // Whoever may write to somebody may also correct what it wrote there.
      scope: message?.chat.address,
      scopeLabel: name == null
          ? null
          : say('sending messages to {name}', {'name': name}),
      facts: ActionFacts(
        operation: act.name,
        content: content,
        recipients: [?name],
        canBeUndone: act != MessageAct.delete,
      ),
    );
  }

  Future<ToolResult> run(
    MessageAct act,
    JsonMap arguments,
    ToolContext context,
  ) async {
    final message = _find(act, arguments, context);
    // The card shows no more of it, so no more of it goes out.
    if (act == MessageAct.react && _signIn(arguments).length > _maxSign) {
      throw const ToolFailure('A reaction is a single emoji.');
    }
    final chat = message.chat;
    final channel = _channelOf(chat.target.channel);
    if (!channel.changes.contains(act)) {
      throw ToolFailure(
        '${channel.name} cannot do that: there is no way to '
        '${switch (act) {
          MessageAct.react => 'react to a message',
          MessageAct.edit => 'correct a message',
          MessageAct.delete => 'delete a message',
        }} there.',
      );
    }
    final outgoing = OutgoingMessage(
      target: chat.target,
      text: act == MessageAct.edit ? _newText(arguments) : '',
      // Whatever asks for permission has done so before this runs.
      isApproved: true,
      change: switch (act) {
        MessageAct.react => MessageChange.react(
          message.externalIds.single,
          _signIn(arguments),
          previous: _messages.signAt(message),
          at: message.at,
        ),
        MessageAct.edit => MessageChange.edit(
          message.externalIds.single,
          at: message.at,
        ),
        MessageAct.delete => MessageChange.delete(
          message.externalIds,
          at: message.at,
        ),
      },
    );
    context.cancel.throwIfCancelled();
    final delivery = await _kernel.deliveries.enqueue(
      outgoing,
      sessionId: context.sessionId,
    );
    final outcome = await context.cancel.race(
      _kernel.deliveries.outcomeOf(delivery.id, within: _patience),
    );
    return _tell(act, chat, outgoing.change!, outcome, context.say);
  }

  /// The message to change. Everything that must not happen ends here, whatever
  /// the rules of the user allow.
  NamedMessage _find(MessageAct act, JsonMap arguments, ToolContext context) {
    final here = _chatOfTurn(context);
    final id = arguments.text('message_id');
    if (id == null && (here == null || act != MessageAct.react)) {
      throw const ToolFailure(
        'Say which message with message_id. Action "list" with the chat as '
        'target shows the ids.',
      );
    }
    final message = id == null
        ? _messages.answeredIn(here!.$1)
        : _messages.find(id, agentId: context.agentId);
    if (message == null) {
      throw const ToolFailure('There is no message in this chat to react to.');
    }
    if (here != null && message.chat.address != addressOf(here.$2)) {
      throw const ToolFailure(
        'From here you can only do that in the chat you are answering.',
      );
    }
    if (act == MessageAct.react) {
      if (message.isOwn) {
        throw const ToolFailure(
          'You can only react to messages of others, not to your own.',
        );
      }
      return message;
    }
    if (!message.isOwn) {
      throw const ToolFailure(
        'You can only correct or delete messages that you sent yourself.',
      );
    }
    if (message.externalIds.isEmpty) {
      throw const ToolFailure(
        'This message has not arrived, so there is nothing to change.',
      );
    }
    if (act == MessageAct.edit &&
        (message.hasFiles || message.externalIds.length > 1)) {
      throw const ToolFailure(
        'A message with files, or one that went out in several parts, cannot '
        'be corrected. Delete it and send another one.',
      );
    }
    return message;
  }

  /// The chat a messenger started this turn in, or null when the turn came from
  /// somewhere else.
  (SessionRecord, DeliveryTarget)? _chatOfTurn(ToolContext context) {
    if (context.principal.rulesOf != Surface.directMessage) return null;
    final session = switch (context.sessionId) {
      final id? => _kernel.sessions.find(id),
      null => null,
    };
    final chat = session == null ? null : chatOf(session);
    if (chat == null) {
      throw const ToolFailure('This conversation is in no messenger.');
    }
    return (session!, chat);
  }

  ChannelView _channelOf(String id) =>
      _kernel.channels?.channels.where((view) => view.id == id).firstOrNull ??
      (throw ToolFailure('$id is not set up.'));

  static String _signIn(JsonMap arguments) =>
      (arguments.str('reaction') ?? '').trim();

  static String _newText(JsonMap arguments) =>
      arguments.text('message') ??
      (throw const ToolFailure('The new text is missing.'));

  static ToolResult _tell(
    MessageAct act,
    KnownChat chat,
    MessageChange change,
    Delivery? outcome,
    Phrases say,
  ) {
    final summary = switch (act) {
      MessageAct.react => say('Reaction for {name}', {'name': chat.name}),
      MessageAct.edit || MessageAct.delete => say('Changed a message'),
    };
    if (outcome == null) {
      return const ToolResult.error('The user stopped this. Do not repeat it.');
    }
    final set = outcome.externalIds.firstOrNull;
    return switch (outcome.status) {
      DeliveryStatus.sent => ToolResult(
        text: switch (act) {
          MessageAct.react when change.sign.isEmpty =>
            'The reaction is gone. Say nothing about it unless asked.',
          MessageAct.react when set != null && set != change.sign =>
            'The messenger has no ${change.sign}, so the reaction is $set.',
          MessageAct.react => 'The reaction is there.',
          MessageAct.edit => 'The message has the new text.',
          MessageAct.delete => 'The message is deleted for everybody.',
        },
        summary: summary,
      ),
      DeliveryStatus.pending || DeliveryStatus.sending => ToolResult(
        text:
            'It is stored and happens as soon as ${chat.target.channel} lets '
            'it through. Do not repeat it.',
        summary: summary,
      ),
      DeliveryStatus.unknown => ToolResult.error(
        'It was not confirmed and may have worked: ${outcome.error ?? ''}',
      ),
      DeliveryStatus.failed => ToolResult.error(
        'It did not work: ${outcome.error ?? ''}',
      ),
    };
  }
}
