import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/channel_event.dart';
import 'chat_origin.dart';
import 'question_texts.dart';

/// A prompt of the agent that is being asked in a chat.
final class AskedPrompt {
  AskedPrompt(this.prompt, this.origin);

  final OpenPrompt prompt;
  final ChatOrigin origin;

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
      channel == origin.channel &&
      event.chat.id == origin.target.chatId &&
      event.chat.threadId == origin.target.threadId &&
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

  String textFor(Phrases say, {required bool hasButtons}) => switch (prompt) {
    final ApprovalPrompt prompt => approvalText(
      prompt,
      say,
      hasButtons: hasButtons,
    ),
    ClarifyPrompt(:final questions) => questionText(
      questions[index],
      say,
      number: index + 1,
      total: questions.length,
      hasButtons: hasButtons,
    ),
  };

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

  /// Whether it had to be asked without buttons.
  bool isText = false;

  /// Set when it is over, whoever answered.
  String? outcome;

  /// Whether the chat shows the outcome, or is about to.
  bool isClosed = false;
}
