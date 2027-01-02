import 'package:fc_runtime/fc_runtime.dart';

import '../adapter/channel_event.dart';
import 'asked_prompt.dart';
import 'chat_origin.dart';
import 'plain_answers.dart';
import 'question_texts.dart';
import 'text.dart';

/// What became of an answer to an approval.
enum GivenReply {
  taken,
  tooLate,

  /// It still waits, but no chat can allow it.
  onlyForApp,
}

/// Reads what the owner writes about the approvals that wait in a chat: the
/// commands `/approve` and `/deny`, and a plain yes or no.
///
/// Nothing is allowed while it is open which question the owner means.
final class ApprovalDesk {
  ApprovalDesk(this._runtime, this._open, {required this._principalOf});

  final ClawRuntime _runtime;

  /// Everything that is asked by now, by the id of the prompt, oldest first.
  final Map<String, AskedPrompt> _open;

  /// The rights a sender has by now.
  final Principal Function(ChatOrigin origin) _principalOf;

  /// The ids behind the numbers of the lists that were sent, by chat. A number
  /// keeps its meaning as long as anything of its list waits.
  final Map<_Chat, List<String>> _numbers = {};

  static ApprovalPrompt _promptOf(AskedPrompt asked) =>
      asked.prompt as ApprovalPrompt;

  /// A list can have several, so each gets a part of the line.
  static String _action(AskedPrompt asked) =>
      label(_promptOf(asked).action, 100);

  List<AskedPrompt> _waitingFor(MessageReceived message, String channel) => [
    for (final asked in _open.values)
      if (asked.prompt is ApprovalPrompt && asked.isFor(message, channel))
        asked,
  ];

  /// Carries out `/approve` and `/deny`. Returns what to say, or null when the
  /// sender may not approve here, who then must not learn that something waits.
  ///
  /// [number] is a place in the list that was sent before, [code] the one that
  /// some questions ask for.
  Future<String?> decide(
    MessageReceived message, {
    required String channel,
    required ApprovalChoice choice,
    required Principal by,
    int? number,
    String? code,
  }) async {
    if (!by.canApprove) return null;
    final open = [
      for (final asked in _waitingFor(message, channel))
        if (!asked.isNewerThan(message)) asked,
    ];
    if (open.isEmpty) return _runtime.say('Nothing waits for your permission.');
    final chat = _chatOf(message, channel);
    final meant = _meant(open, chat, message.quoted, number, code);
    if (meant == null) {
      _countGuess(open, code);
      return _unclear(open, chat);
    }
    if (choice == ApprovalChoice.deny) return _deny(meant);
    if (meant.length > 1) {
      _countGuess(open, code);
      return _several(open, chat);
    }
    final asked = meant.single;
    final prompt = _promptOf(asked);
    if (!prompt.choices.contains(choice)) {
      return _runtime.say(
        'This can only be allowed once. Answer with /approve or /deny.',
      );
    }
    return _refusal(asked, code) ?? await _allow(asked, choice);
  }

  /// The ones of [open] that an answer is for: all of them when it names none,
  /// and null when it names something that does not wait.
  List<AskedPrompt>? _meant(
    List<AskedPrompt> open,
    _Chat chat,
    QuotedMessage? quoted,
    int? number,
    String? code,
  ) {
    final numbers = _numbersOf(chat);
    if (number != null && (numbers != null || open.length > 1)) {
      final id = number < 1 ? null : numbers?.elementAtOrNull(number - 1);
      final asked = open.where((asked) => asked.prompt.id == id).firstOrNull;
      return asked == null ? null : [asked];
    }
    final asked =
        (quoted == null ? null : _quoted(open, quoted)) ??
        // It stands in one question only.
        open
            .where(
              (asked) => code != null && _promptOf(asked).typedCode == code,
            )
            .firstOrNull;
    if (asked != null) return [asked];
    return quoted == null ? open : null;
  }

  static AskedPrompt? _quoted(List<AskedPrompt> open, QuotedMessage quoted) =>
      open
          .where((asked) => asked.shown?.isQuotedBy(quoted) ?? false)
          .firstOrNull;

  /// Reads [message] as a yes or a no to the question that waits. Null when it
  /// is an ordinary message; otherwise it is used up, and the result carries it
  /// out and returns what to say.
  ///
  /// It gives less than a command, because people write such words all day: only
  /// once, and only when nothing else can be meant. [isForQuestion] says that the
  /// agent waits for words in this chat as well.
  Future<String> Function()? plainAnswer(
    MessageReceived message, {
    required String channel,
    required Principal by,
    required bool isForQuestion,
  }) {
    final isYes = _readPlain(message, by);
    if (isYes == null) return null;
    final open = _waitingFor(message, channel);
    if (open.isEmpty) return null;
    if (message.quoted case final quoted?) {
      final asked = _quoted(open, quoted);
      // It answers something else that stands in the chat.
      if (asked == null) return null;
      final why = _whyNotPlain(asked, message, isYes: isYes);
      return () async => why ?? await _carryOut(asked, isYes: isYes);
    }
    if (isForQuestion) return null;
    if (open.length > 1) {
      return () async => _several(open, _chatOf(message, channel));
    }
    final asked = open.single;
    if (asked.isBeside) {
      // The conversation of this chat can have asked something, too. What it
      // wrote below the question is what a yes is for.
      if (asked.shown?.isBuried ?? false) return null;
      return () async => _unclear(open, _chatOf(message, channel));
    }
    final why =
        _whyNotPlain(asked, message, isYes: isYes) ??
        (asked.shown!.isBuried
            ? _didNotCount(
                _runtime.say(
                  'Your answer did not count, because something else was written '
                  'after this question: {action}',
                  {'action': _action(asked)},
                ),
              )
            : null);
    return () async => why ?? await _carryOut(asked, isYes: isYes);
  }

  bool? _readPlain(MessageReceived message, Principal by) =>
      by.canApprove && message.files.isEmpty && message.forwarded.isEmpty
      ? readPlainAnswer(message.text, language: _runtime.say.language)
      : null;

  Future<String> _carryOut(AskedPrompt asked, {required bool isYes}) =>
      isYes ? _allow(asked, ApprovalChoice.once) : _deny([asked]);

  /// What to say when a plain word cannot answer [asked]. It is no attempt at
  /// the code.
  String? _whyNotPlain(
    AskedPrompt asked,
    MessageReceived message, {
    required bool isYes,
  }) {
    final prompt = _promptOf(asked);
    if (!prompt.canBeAllowedInChats || prompt.typedCode != null) {
      return isYes ? _how(asked) : howToRefuse(_runtime.say);
    }
    return asked.isShownAfter(message)
        ? _didNotCount(
            _runtime.say(
              'Your answer did not count, because it was sent before this '
              'question: {action}',
              {'action': _action(asked)},
            ),
          )
        : null;
  }

  String _didNotCount(String why) => '$why\n${answerWithCommand(_runtime.say)}';

  /// What to say to the owner who writes something else while an approval waits,
  /// once for each. After a word that could have been an answer, always. Null
  /// when there is nothing to say.
  String? reminder(
    MessageReceived message, {
    required String channel,
    required Principal by,
  }) {
    if (!by.canApprove) return null;
    final open = _waitingFor(message, channel);
    final news = [
      for (final asked in open)
        if (!asked.isShownAfter(message) && !asked.shown!.isRemindedOf) asked,
    ];
    if (open.isEmpty || news.isEmpty && _readPlain(message, by) == null) {
      return null;
    }
    for (final asked in news) {
      asked.shown!.isRemindedOf = true;
    }
    if (open.length > 1) return _several(open, _chatOf(message, channel));
    final waits = _runtime.say(
      'This still waits for your permission: {action}',
      {'action': _action(open.single)},
    );
    return '$waits\n${_how(open.single)}';
  }

  /// How to answer [asked], which may have run out of attempts.
  String _how(AskedPrompt asked) {
    final prompt = _promptOf(asked);
    final hasButtons = asked.shown?.isText != true;
    return prompt.canBeAllowedInChats &&
            !hasButtons &&
            asked.wrongCodes >= _attempts
        ? '${onlyForApp(_runtime.say)}\n${howToRefuse(_runtime.say)}'
        : howToAnswer(
            prompt,
            _runtime.say,
            hasButtons: hasButtons,
            isBeside: asked.isBeside,
          );
  }

  String _unclear(List<AskedPrompt> open, _Chat chat) => _list(
    open,
    chat,
    _runtime.say(
      'Your answer did not count, because I cannot tell which question it '
      'was for.',
    ),
  );

  String _several(List<AskedPrompt> open, _Chat chat) => _list(
    open,
    chat,
    _runtime.say(
      'Several actions wait for your answer. Answer them one by one.',
    ),
  );

  String _list(List<AskedPrompt> open, _Chat chat, String opening) {
    final numbers = _numbersOf(chat) ?? (_numbers[chat] = []);
    for (final asked in open) {
      if (!numbers.contains(asked.prompt.id)) numbers.add(asked.prompt.id);
    }
    final lines = [
      for (final asked in open)
        (numbers.indexOf(asked.prompt.id) + 1, _action(asked)),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    return [
      opening,
      [for (final (number, action) in lines) '$number. $action'].join('\n'),
      _runtime.say('Answer with /approve {number} or /deny {number}.', {
        'number': '${lines.first.$1}',
      }),
    ].join('\n\n');
  }

  /// The numbers of the last list in [chat], while anything of it waits.
  List<String>? _numbersOf(_Chat chat) {
    final numbers = _numbers[chat];
    if (numbers == null || numbers.any(_open.containsKey)) return numbers;
    _numbers.remove(chat);
    return null;
  }

  static _Chat _chatOf(MessageReceived message, String channel) => (
    channel: channel,
    chatId: message.chat.id,
    threadId: message.chat.threadId,
  );

  /// What to say when a permission was written without the code it needs. An
  /// agent with the messenger of the user could have sent it, so it does not get
  /// many attempts.
  String? _refusal(AskedPrompt asked, String? code) {
    final prompt = _promptOf(asked);
    if (prompt.goesOnInApp) return goesOnInApp(_runtime.say);
    if (prompt.isDecidedOnPhone) return onlyOnPhone(_runtime.say);
    final needed = prompt.typedCode;
    if (needed == null || prompt.isOnlyForApp) return null;
    if (asked.shown?.isText != true) return onlyButtons(_runtime.say);
    if (asked.wrongCodes >= _attempts) return onlyForApp(_runtime.say);
    if (code == needed) return null;
    asked.wrongCodes++;
    return asked.wrongCodes >= _attempts
        ? onlyForApp(_runtime.say)
        : codeIsMissing(_runtime.say);
  }

  /// A [code] that fits none of [open] is an attempt at each of them.
  void _countGuess(List<AskedPrompt> open, String? code) {
    if (code == null) return;
    for (final asked in open) {
      if (_promptOf(asked).typedCode != null) asked.wrongCodes++;
    }
  }

  static const int _attempts = 3;

  Future<String> _allow(AskedPrompt asked, ApprovalChoice choice) async =>
      switch (await give(asked, choice)) {
        GivenReply.tooLate => _runtime.say('It is too late for that.'),
        GivenReply.onlyForApp => whyNotHere(_promptOf(asked), _runtime.say),
        // The owner has to see which one it was.
        GivenReply.taken => _runtime.say('Allowed: {action}', {
          'action': _action(asked),
        }),
      };

  Future<String> _deny(List<AskedPrompt> meant) async {
    final refused = [
      for (final asked in meant)
        if (await give(asked, ApprovalChoice.deny) == GivenReply.taken)
          _action(asked),
    ];
    return refused.isEmpty
        ? _runtime.say('It is too late for that.')
        : _runtime.say('Not allowed: {action}', {
            'action': _runtime.say.list(refused),
          });
  }

  /// Passes [choice] on, which the owner has made for [asked] in its chat.
  Future<GivenReply> give(AskedPrompt asked, ApprovalChoice choice) async {
    final by = _principalOf(asked.origin);
    // Whoever is no longer an owner cannot use the buttons that are left.
    if (!by.canApprove) return GivenReply.tooLate;
    asked.isAnsweredHere = true;
    try {
      final status = await _runtime.interactions.approve(
        asked.prompt.id,
        choice,
        by: by,
      );
      return status == AnswerStatus.resolved
          ? GivenReply.taken
          : GivenReply.tooLate;
    } on RuntimeRefusal catch (refusal) {
      if (refusal.reason != RefusalReason.permissionDenied) rethrow;
      // An agent took the screen after this was asked here.
      asked.isAnsweredHere = false;
      return GivenReply.onlyForApp;
    }
  }

  void close() => _numbers.clear();
}

/// As an answer names it, with the thread that [ChatKey] may leave out.
typedef _Chat = ({String channel, String chatId, String? threadId});
