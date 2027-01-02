import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/channel_event.dart';
import 'chat_origin.dart';
import 'question_texts.dart';
import 'text.dart';

/// A prompt of the agent that is being asked in a chat.
final class AskedPrompt {
  AskedPrompt(this.prompt, this.origin, {this.task});

  final OpenPrompt prompt;
  final ChatOrigin origin;

  /// What is being worked on beside the conversation of this chat. Null when that
  /// conversation asks itself.
  final String? task;

  /// Whether what is written in the chat belongs to another conversation, unless
  /// it names this question.
  bool get isBeside => task != null;

  /// By question id.
  final Map<String, String> answers = {};

  /// Which question of a [ClarifyPrompt] is being asked.
  int index = 0;

  /// Null until it could be asked.
  ShownQuestion? shown;
  bool isAnsweredHere = false;

  /// How often somebody wrote a permission here without the code it needs.
  int wrongCodes = 0;

  ClarifyQuestion? get question => switch (prompt) {
    ClarifyPrompt(:final questions) => questions[index],
    ApprovalPrompt() => null,
  };

  bool isFor(ChannelEvent event, String channel) =>
      event.chat.threadId == origin.target.threadId &&
      isForInSomeThread(event, channel);

  /// [isFor] for an event that names this question itself, because a messenger
  /// does not always say in which thread something happened.
  bool isForInSomeThread(ChannelEvent event, String channel) =>
      channel == origin.channel &&
      event.chat.id == origin.target.chatId &&
      (event.sender.id == origin.sender.id ||
          event.sender.aliases.contains(origin.sender.id));

  /// Whether [event] was written before this was asked, and only arrived later.
  /// It then means something else, such as an earlier request that is over by
  /// now. The clocks of the phone and the service may differ a little.
  ///
  /// [isExact] allows for no more than services that count in seconds: an agent
  /// that can write in this chat rests while something is asked, so what is older
  /// can be its own answer.
  bool isNewerThan(ChannelEvent event, {bool isExact = false}) =>
      prompt.createdAt.difference(event.at) >
      (isExact ? const Duration(seconds: 1) : const Duration(minutes: 2));

  /// Whether [event] was there before this stood in the chat. Unlike
  /// [isNewerThan] it counts from when the question went out, which can be long
  /// after it came up, and makes no allowance for clocks that differ.
  bool isShownAfter(ChannelEvent event) {
    final shown = this.shown;
    final askedAt = shown?.askedAt;
    return shown == null ||
        askedAt == null ||
        !shown.isOut ||
        // Some services count in seconds.
        askedAt.difference(event.at) > const Duration(seconds: 1);
  }

  /// Which task [text] is about, where the chat does not show it.
  String named(Phrases say, String text) {
    // It can come from a model, so nothing in it may pass for formatting.
    final name = label((task ?? '').replaceAll('`', "'"), 60);
    return name.isEmpty
        ? text
        : '${say('For this task: `{task}`', {'task': name})}\n\n$text';
  }

  String textFor(
    Phrases say, {
    required bool hasButtons,
    required bool canQuote,
  }) => named(say, _textFor(say, hasButtons: hasButtons, canQuote: canQuote));

  String _textFor(
    Phrases say, {
    required bool hasButtons,
    required bool canQuote,
  }) => switch (prompt) {
    final ApprovalPrompt prompt => approvalText(
      prompt,
      say,
      hasButtons: hasButtons,
      reply: _replyWith(canQuote: canQuote),
    ),
    ClarifyPrompt(:final questions) => questionText(
      questions[index],
      say,
      number: index + 1,
      total: questions.length,
      hasButtons: hasButtons,
      reply: _replyWith(canQuote: canQuote),
    ),
  };

  ReplyBy _replyWith({required bool canQuote}) => !isBeside
      ? ReplyBy.nextMessage
      : canQuote
      ? ReplyBy.quote
      : ReplyBy.neither;

  /// Buttons for what is [shown], which learns what they stand for. None when
  /// it cannot be answered with one tap.
  List<ChannelButton> makeButtons(Phrases say) {
    ChannelButton button(
      String label,
      Object answer, [
      ButtonStyle style = ButtonStyle.plain,
    ]) {
      // Belongs to this question and to nobody who has not seen it.
      final value = '${ShownQuestion.buttonPrefix}${randomToken(16)}';
      shown!.buttons[value] = answer;
      return ChannelButton(label: label, value: value, style: style);
    }

    switch (prompt) {
      case ApprovalPrompt(:final choices, :final canBeAllowedInChats):
        return [
          if (canBeAllowedInChats)
            button(
              say('Allow once'),
              ApprovalChoice.once,
              ButtonStyle.positive,
            ),
          if (canBeAllowedInChats && choices.contains(ApprovalChoice.always))
            button(say('Always'), ApprovalChoice.always),
          button(
            say('Don’t allow'),
            ApprovalChoice.deny,
            ButtonStyle.destructive,
          ),
        ];
      case ClarifyPrompt():
        final ClarifyQuestion(:choices, :allowsSeveral) = question!;
        if (allowsSeveral) return const [];
        final areShort = fitButtons(choices);
        return [
          for (final (index, choice) in choices.indexed)
            button(areShort ? choice : '${index + 1}', choice),
        ];
    }
  }
}

/// One message that asks something.
final class ShownQuestion {
  /// What the values of all buttons start with.
  static const String buttonPrefix = 'q.';

  String text = '';

  /// What each button stands for: an [ApprovalChoice] or the text of a choice.
  final Map<String, Object> buttons = {};

  /// Null without buttons, and until the message arrived.
  String? messageId;

  /// The messages it consists of, as the channel names them. A long one without
  /// buttons becomes several.
  final Set<String> ids = {};

  /// Whether it had to be asked without buttons.
  bool isText = false;

  /// When it was handed to the channel, and whether that has it by now.
  DateTime? askedAt;
  bool isOut = false;

  /// Whether something else that could be a question came below it.
  bool isBuried = false;

  /// Whether the owner, who wrote about something else, was told that this waits.
  bool isRemindedOf = false;

  /// Whether [quoted] is this question.
  bool isQuotedBy(QuotedMessage quoted) => ids.any(
    // Signal names a message by its time, and a quote has the author behind it.
    (id) => quoted.id == id || quoted.id.startsWith('$id:'),
  );

  /// Set when it is over, whoever answered.
  String? outcome;

  /// Whether the chat shows the outcome, or is about to.
  bool isClosed = false;
}
