import 'package:fc_client/fc_client.dart'
    show ApprovalAsk, ApprovalChoice, Ask, QuestionAsk;
import 'package:fc_native/fc_native.dart' show NoticeButton;
import 'package:flutter/widgets.dart' show StringCharacters;

import '../../app/look/deeds.dart';
import '../../words/words.dart';

/// Which buttons a notification can have.
abstract final class NoticeButtons {
  static const String allow = 'allow';
  static const String deny = 'deny';
  static const String reply = 'reply';
  static const String stop = 'stop';

  /// Followed by the position of the choice.
  static const String choice = 'choice:';

  /// Whether [id] only stops or refuses something. All others say something to
  /// an agent or to somebody else, which nobody but the owner may do.
  static bool isHarmless(String id) => id == deny || id == stop;
}

/// What an agent asks for, in the space of a notification, and what can be
/// answered there.
final class AskTexts {
  const AskTexts(this._words);

  /// More than this is cut off by the system or not read. A request that is
  /// longer can only be allowed in the app, where all of it can be seen.
  static const int mostToAllow = 400;
  static const int _mostLines = 8;

  final Words _words;

  /// What an agent wants, shortened when it is too long.
  ({String title, String body}) textOf(Ask ask, String agent) => switch (ask) {
    final ApprovalAsk ask => (
      title: ask.goesOnInApp && deedOfAsk(ask) != Deed.addService
          ? _words.askNeedsYou(agent)
          : _words.wants(agent, deedOfAsk(ask), tool: ask.toolName),
      body: shortened(_whole(ask)),
    ),
    QuestionAsk(:final questions) => (
      title: _words.askQuestions(agent, questions.length),
      body: shortened(
        questions.map((question) => _words.revealed(question.text)).join('\n'),
      ),
    ),
  };

  /// Those that need no more than what the notification shows. With [isLocked],
  /// the app asks for its owner before anything is allowed or answered.
  List<NoticeButton> buttonsOf(
    Ask ask, {
    required bool showsContent,
    required bool isLocked,
  }) => switch (ask) {
    final ApprovalAsk ask => [
      // What goes on in the app is allowed there, where a tap leads.
      if (ask.choices.contains(ApprovalChoice.once) &&
          !ask.goesOnInApp &&
          showsContent &&
          _isAllThere(ask))
        noticeButton(
          NoticeButtons.allow,
          _words.chatAllowOnce,
          // Whoever finds the phone must not be able to allow anything.
          needsUnlock: true,
          opensApp: isLocked,
        ),
      if (ask.choices.contains(ApprovalChoice.deny))
        noticeButton(NoticeButtons.deny, _words.chatDontAllow),
    ],
    // One button instead of all choices: each would do the same.
    QuestionAsk(questions: [final question])
        when !question.isSecret && showsContent && isLocked =>
      [
        noticeButton(
          NoticeButtons.reply,
          _words.noticeReply,
          needsUnlock: true,
          opensApp: true,
        ),
      ],
    QuestionAsk(questions: [final question])
        when !question.isSecret && showsContent =>
      [
        if (!question.allowsSeveral &&
            question.text.length <= mostToAllow &&
            question.choices.length <= (question.allowsOther ? 2 : 3) &&
            // All of them or none.
            question.choices.every((choice) => choice.value.length <= 40))
          for (final (index, choice) in question.choices.indexed)
            noticeButton(
              '${NoticeButtons.choice}$index',
              _words.revealed(choice.value),
              needsUnlock: true,
            ),
        if (question.allowsOther || question.choices.isEmpty)
          noticeButton(
            NoticeButtons.reply,
            _words.noticeReply,
            needsUnlock: true,
            hint: _words.chatSendAnswer,
          ),
      ],
    QuestionAsk() => const [],
  };

  /// Whether the notification shows everything there is to know before one can
  /// say yes.
  bool _isAllThere(ApprovalAsk ask) {
    final text = _whole(ask);
    return ask.action.trim().isNotEmpty &&
        ask.diff == null &&
        ask.items.isEmpty &&
        text.length <= mostToAllow &&
        '\n'.allMatches(text).length < _mostLines;
  }

  String _whole(ApprovalAsk ask) {
    // What the machine says in its own words comes after the facts.
    final parts = [
      ask.action,
      ...ask.recipients,
      ?ask.path,
      ?ask.site,
      ?ask.runsOn,
      ?ask.reason,
      if (ask.action.trim().isEmpty) ?ask.explanation,
      for (final item in ask.items) _words.appNamed(item.name, item.summary),
    ];
    return {
      for (final part in parts)
        if (part.trim().isNotEmpty) _words.revealed(part.trim()),
    }.join('\n');
  }
}

/// What the user has said to [ask] with [button], and with [text] where they
/// have written something. Null when that is no answer.
Map<String, List<String>>? answersOf(
  QuestionAsk ask,
  String button, [
  String? text,
]) {
  if (ask.questions case [final question]) {
    final written = text?.trim() ?? '';
    if (button == NoticeButtons.reply && written.isNotEmpty) {
      return {
        question.id: [written],
      };
    }
    if (button.startsWith(NoticeButtons.choice)) {
      final index = int.tryParse(button.substring(NoticeButtons.choice.length));
      final choice = question.choices.elementAtOrNull(index ?? 1 << 30);
      if (choice != null) {
        return {
          question.id: [choice.value],
        };
      }
    }
  }
  return null;
}

NoticeButton noticeButton(
  String id,
  String label, {
  bool needsUnlock = false,
  bool opensApp = false,
  String? hint,
}) => NoticeButton(
  id: id,
  label: label,
  isDestructive: false,
  needsUnlock: needsUnlock,
  replyHint: hint,
  opensApp: opensApp,
);

const int _mostText = 1000;

/// Notifications have a limit of their own, but the system refuses those that
/// are far too long.
String shortened(String text) => text.length <= _mostText
    ? text
    : '${text.characters.take(_mostText).string.trimRight()}…';
