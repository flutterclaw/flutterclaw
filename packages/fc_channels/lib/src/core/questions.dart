import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/channel_event.dart';
import 'approval_desk.dart';
import 'asked_prompt.dart';
import 'chat_origin.dart';
import 'closed_questions.dart';
import 'outlets.dart';
import 'plain_answers.dart';
import 'question_texts.dart';

final Logger _log = Logger('fc.channels.questions');

/// Asks in a chat what the agent wants to know from the person who writes
/// there.
///
/// An approval is shown to nobody but the owner, in a direct chat, also when they
/// asked for something in a group. Everybody else waits while the owner is asked
/// on the phone.
final class Questions {
  Questions(
    this._runtime, {
    required this._origins,
    required this._outlets,
    required this._principalOf,
    required this._clock,
  });

  final ClawRuntime _runtime;
  final ChatOrigins _origins;
  final Outlets _outlets;

  /// The rights a sender has by now.
  final Principal Function(ChatOrigin origin) _principalOf;
  final Clock _clock;

  /// By the id of the prompt, oldest first.
  final Map<String, AskedPrompt> _open = {};

  /// The approvals among them, as the owner answers them with words.
  late final ApprovalDesk approvals = ApprovalDesk(
    _runtime,
    _open,
    principalOf: _principalOf,
  );

  late final ClosedQuestions _over = ClosedQuestions(_runtime, _outlets);

  void on(RuntimeEvent event) {
    switch (event) {
      case PromptOpened(:final prompt):
        _opened(prompt);
      case PromptSettled():
        _settled(event);
      default:
        break;
    }
  }

  /// Takes over what the agent asked before the channels were ready.
  void joinRunning() {
    for (final prompt in _runtime.interactions.open()) {
      if (!_open.containsKey(prompt.id)) _opened(prompt);
    }
  }

  /// Asks again what could not be asked while [channel] was not connected.
  void retry(String channel) {
    for (final asked in _open.values) {
      if (asked.origin.channel == channel && asked.shown == null) {
        unawaited(_ask(asked));
      }
    }
  }

  void _opened(OpenPrompt prompt) {
    if (_runtime.sessions.find(prompt.sessionId) == null) return;
    var origin = _origins.asking(prompt);
    if (origin != null && prompt is ApprovalPrompt) origin = _inPrivate(origin);
    if (origin == null) return;
    final asked = _open[prompt.id] = AskedPrompt(
      prompt,
      origin,
      task: _origins.taskBeside(prompt),
    );
    unawaited(_ask(asked));
  }

  /// Where whoever is behind [origin] can be asked for a permission: the direct
  /// chat with the owner. Null for everybody else, and for an owner who has only
  /// written in groups.
  ChatOrigin? _inPrivate(ChatOrigin origin) {
    final by = _principalOf(origin);
    if (by.canApprove) return origin;
    if (!by.isOwnerInGroup) return null;
    final sender = origin.sender;
    final chat = _runtime.deliveries.ownersChat(
      origin.channel,
      among: {sender.id, ...sender.aliases},
    );
    return chat == null
        ? null
        : ChatOrigin(target: chat, kind: ChatKind.direct, sender: sender);
  }

  Future<void> _ask(AskedPrompt asked) async {
    final shown = asked.shown = ShownQuestion();
    final target = asked.origin.target;
    final ChannelTraits(:hasButtons, :canQuote) = _outlets.traitsOf(
      target.channel,
    );
    final buttons = hasButtons
        ? asked.makeButtons(_runtime.say)
        : const <ChannelButton>[];
    shown.text = asked.textFor(
      _runtime.say,
      hasButtons: buttons.isNotEmpty,
      canQuote: canQuote,
    );
    try {
      if (buttons.isNotEmpty) {
        try {
          shown.messageId = await _outlets.run(target, (adapter, cancel) async {
            _goesOut(shown, target);
            final id = await adapter.ask(
              target,
              shown.text,
              buttons,
              cancel: cancel,
            );
            shown
              ..ids.add(id)
              ..isOut = true;
            return id;
          });
          // It may have been answered on the way.
          await _over.show(target, shown);
          return;
        } on ChannelProblem catch (problem) {
          if (!_outlets.canSend(target.channel)) rethrow;
          _log.info('No buttons on ${target.channel}: ${problem.runtimeType}');
          shown.text = asked.textFor(
            _runtime.say,
            hasButtons: false,
            canQuote: canQuote,
          );
        }
      }
      // The buttons stay valid: they may have arrived in spite of the problem.
      shown.isText = true;
      if (shown.outcome == null) await _say(target, shown.text, shown: shown);
    } on Exception catch (error) {
      // The owner still has the notification on the phone.
      if (identical(asked.shown, shown)) asked.shown = null;
      _log.warning(
        'A question could not be asked on ${target.channel}: '
        '${error.runtimeType}',
      );
    }
  }

  /// [shown] is about to appear below everything else in [target].
  void _goesOut(ShownQuestion shown, DeliveryTarget target) {
    shown.askedAt = _clock.now();
    _bury(target);
  }

  /// What is asked in [target] is not the last thing there any more.
  void _bury(DeliveryTarget target) {
    for (final AskedPrompt(:origin, :shown) in _open.values) {
      if (shown != null && shown.isOut && _isSameChat(origin.target, target)) {
        shown.isBuried = true;
      }
    }
  }

  static bool _isSameChat(DeliveryTarget a, DeliveryTarget b) =>
      a.channel == b.channel &&
      a.chatId == b.chatId &&
      a.threadId == b.threadId;

  /// Hears of [message] right before it goes out. What an agent writes below a
  /// question could be a question too, and a yes then belongs to that.
  void noteMessage(OutgoingMessage message) {
    // The app asks nothing in its own words. Without sound come reminders and
    // what the agent said before it asked.
    if (message.isByApp || message.isSilent || message.change != null) return;
    _bury(message.target);
  }

  /// Sends [text], which is the question [shown] when there is one.
  Future<void> _say(
    DeliveryTarget target,
    String text, {
    ShownQuestion? shown,
  }) async {
    final outcome = await _outlets.run(target, (adapter, cancel) async {
      if (shown != null) _goesOut(shown, target);
      final outcome = await adapter.send(
        OutgoingMessage(target: target, text: text),
        cancel: cancel,
      );
      if (shown != null) {
        if (outcome case SendSucceeded(:final externalIds)) {
          shown.ids.addAll(externalIds);
        }
        // Without a word from the service it may stand there.
        shown.isOut = outcome is SendSucceeded || outcome is SendUncertain;
      }
      return outcome;
    });
    if (outcome
        case SendDeferred(:final reason) || SendRefused(:final reason)) {
      throw ChannelProblem.passing(reason);
    }
  }

  /// Takes a tap on a button. Taps of other people, on old buttons and with
  /// invented values change nothing.
  Future<void> press(ButtonPressed event, {required String channel}) async {
    final asked = _open.values
        .where(
          (asked) => asked.shown?.buttons.containsKey(event.value) ?? false,
        )
        .firstOrNull;
    if (asked == null) return _over.press(event, channel: channel);
    // The value of a button belongs to one question only.
    final isTheirs = event.messageId == null
        ? asked.isForInSomeThread(event, channel)
        : asked.isFor(event, channel);
    if (!isTheirs) return;
    switch (asked.shown!.buttons[event.value]) {
      case final ApprovalChoice choice:
        if (await approvals.give(asked, choice) == GivenReply.onlyForApp) {
          await _tell(
            asked.origin.target,
            whyNotHere(asked.prompt as ApprovalPrompt, _runtime.say),
          );
        }
      case final String answer:
        await _answer(asked, answer);
    }
  }

  /// Whether the next message of the sender in this chat is an answer.
  bool isWaitingFor(ChannelEvent event, {required String channel}) =>
      _clarifyFor(event, channel) != null;

  /// The question that [event] quotes, or the one of the conversation here,
  /// which takes every message.
  AskedPrompt? _clarifyFor(ChannelEvent event, String channel) {
    final quoted = event is MessageReceived ? event.quoted : null;
    AskedPrompt? own;
    for (final asked in _open.values) {
      final shown = asked.shown;
      if (asked.prompt is! ClarifyPrompt ||
          shown == null ||
          !asked.isFor(event, channel)) {
        continue;
      }
      final isNewer = asked.isNewerThan(event, isExact: _isInReach);
      if (quoted != null && shown.isQuotedBy(quoted)) {
        return isNewer ? null : asked;
      }
      if (isNewer) continue;
      if (!asked.isBeside) own ??= asked;
    }
    return own;
  }

  /// What a thumb on a question that still waits says, as the reply that would
  /// have said the same. Null for every other reaction: somebody who likes a
  /// message wants no answer.
  MessageReceived? saidWith(ReactionGiven event, {required String channel}) {
    final isYes = readThumb(event.emoji);
    if (isYes == null) return null;
    final quoted = QuotedMessage(id: event.messageId, isOurs: true);
    final asked = _open.values
        .where(
          (asked) =>
              (asked.shown?.isQuotedBy(quoted) ?? false) &&
              asked.isForInSomeThread(event, channel),
        )
        .firstOrNull;
    final text = switch (asked?.question) {
      null => event.emoji,
      final question => choiceMeant(
        question,
        isYes: isYes,
        language: _runtime.say.language,
      ),
    };
    if (asked == null || text == null) return null;
    return MessageReceived(
      id: event.id,
      chat: ChatRef(
        id: event.chat.id,
        kind: event.chat.kind,
        threadId: asked.origin.target.threadId,
        title: event.chat.title,
      ),
      sender: event.sender,
      at: event.at,
      text: text,
      quoted: quoted,
    );
  }

  /// Whether an agent could have written what comes from the owner.
  bool get _isInReach => _runtime.host.tools.screenReach != ScreenReach.nobody;

  /// Takes [message] as an answer to the question that waits for it. False when
  /// the question is over by now, and [message] is an ordinary one.
  Future<bool> answer(
    MessageReceived message, {
    required String channel,
  }) async {
    final asked = _clarifyFor(message, channel);
    return asked != null &&
        await _answer(asked, readAnswer(asked.question!, message.text));
  }

  /// Ends the question that waits for the sender of [message], who writes about
  /// something else. The agent then ends its turn and reads the message.
  Future<void> withdraw(
    MessageReceived message, {
    required String channel,
  }) async {
    final asked = _clarifyFor(message, channel);
    // Other work goes on with its question, whatever is written here.
    if (asked == null || asked.isBeside) return;
    asked.isAnsweredHere = true;
    await _runtime.interactions.answer(
      asked.prompt.id,
      const {},
      by: _principalOf(asked.origin),
    );
  }

  /// False when it had no effect. Timers stand still while the phone sleeps, so
  /// a question can look open although its time is over.
  Future<bool> _answer(AskedPrompt asked, String answer) async {
    final ClarifyPrompt(:id, :sessionId, :questions) =
        asked.prompt as ClarifyPrompt;
    final question = asked.question!.id;
    asked.answers[question] = answer;
    asked.isAnsweredHere = true;
    final interactions = _runtime.interactions;
    final keeping = interactions.keepAnswers(id, {
      question: answer,
    }, by: _principalOf(asked.origin));
    // The next question is asked before anything is waited for: what the user
    // writes now belongs to it.
    final isOpen = interactions
        .open(sessionId: sessionId)
        .any((prompt) => prompt.id == id);
    if (isOpen && asked.index + 1 < questions.length) {
      final shown = asked.shown;
      asked
        ..index += 1
        ..isAnsweredHere = false;
      if (shown != null) _over.add(asked.origin.target, shown, answer);
      unawaited(_ask(asked));
    }
    return await keeping == AnswerStatus.resolved;
  }

  void _settled(PromptSettled event) {
    final asked = _open.remove(event.prompt.id);
    final shown = asked?.shown;
    if (asked == null || shown == null) return;
    final outcome = switch (event.prompt) {
      ApprovalPrompt() => approvalOutcome(event, _runtime.say),
      ClarifyPrompt() => switch (event.by) {
        PromptSettledBy.answer =>
          asked.answers[asked.question!.id] ?? _runtime.say('Answered.'),
        PromptSettledBy.timeout when event.isPartlyAnswered => _runtime.say(
          'Time is up. The answers given so far count.',
        ),
        PromptSettledBy.timeout => _runtime.say('Nobody answered in time.'),
        PromptSettledBy.stop ||
        PromptSettledBy.policy => _runtime.say('Not needed any more.'),
      },
    };
    _over.add(asked.origin.target, shown, outcome);
    // Without buttons there is nothing to close, but whoever still thinks about
    // an answer must know that it is over.
    if (shown.isText &&
        !(asked.isAnsweredHere && event.by == PromptSettledBy.answer)) {
      unawaited(
        _tell(
          asked.origin.target,
          asked.named(
            _runtime.say,
            '${_runtime.say('The question is closed.')}\n$outcome',
          ),
        ),
      );
    }
  }

  Future<void> _tell(DeliveryTarget target, String text) async {
    try {
      await _say(target, text);
    } on Exception catch (error) {
      _log.info('A word about a question was lost: ${error.runtimeType}');
    }
  }

  void close() {
    _open.clear();
    approvals.close();
    _over.clear();
  }
}
