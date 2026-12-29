import 'dart:async';

import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/channel_event.dart';
import 'asked_prompt.dart';
import 'chat_origin.dart';
import 'outlets.dart';
import 'question_texts.dart';
import 'text.dart';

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
  });

  final ClawRuntime _runtime;
  final ChatOrigins _origins;
  final Outlets _outlets;

  /// The rights a sender has by now.
  final Principal Function(ChatOrigin origin) _principalOf;

  /// By the id of the prompt, oldest first.
  final Map<String, AskedPrompt> _open = {};

  /// Questions that are over, by the values of their buttons: people tap twice.
  final Map<String, (DeliveryTarget, ShownQuestion)> _over = {};
  static const int _maxOver = 100;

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
    var origin = _origins.ofRunning(prompt.sessionId);
    if (origin != null && prompt is ApprovalPrompt) origin = _inPrivate(origin);
    if (origin == null) return;
    final asked = _open[prompt.id] = AskedPrompt(prompt, origin);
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
    final hasButtons = _outlets.traitsOf(target.channel).hasButtons;
    final buttons = hasButtons
        ? asked.makeButtons(_runtime.say)
        : const <ChannelButton>[];
    shown.text = asked.textFor(_runtime.say, hasButtons: buttons.isNotEmpty);
    try {
      if (buttons.isNotEmpty) {
        try {
          shown.messageId = await _outlets.run(
            target,
            (adapter, cancel) =>
                adapter.ask(target, shown.text, buttons, cancel: cancel),
          );
          // It may have been answered on the way.
          await _closeMessage(target, shown);
          return;
        } on ChannelProblem catch (problem) {
          if (!_outlets.canSend(target.channel)) rethrow;
          _log.info('No buttons on ${target.channel}: ${problem.runtimeType}');
          shown.text = asked.textFor(_runtime.say, hasButtons: false);
        }
      }
      // The buttons stay valid: they may have arrived in spite of the problem.
      shown.isText = true;
      if (shown.outcome == null) await _say(target, shown.text);
    } on Exception catch (error) {
      // The owner still has the notification on the phone.
      if (identical(asked.shown, shown)) asked.shown = null;
      _log.warning(
        'A question could not be asked on ${target.channel}: '
        '${error.runtimeType}',
      );
    }
  }

  Future<void> _say(DeliveryTarget target, String text) async {
    final outcome = await _outlets.run(
      target,
      (adapter, cancel) => adapter.send(
        OutgoingMessage(target: target, text: text),
        cancel: cancel,
      ),
    );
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
    if (asked == null) {
      final messageId = event.messageId;
      if (_over[event.value] case (final target, final shown)?) {
        await _closeMessage(target, shown);
      } else if (event.value.startsWith(ShownQuestion.buttonPrefix) &&
          messageId != null) {
        await _closeOld(event, channel, messageId);
      }
      return;
    }
    if (!asked.isFor(event, channel)) return;
    switch (asked.shown!.buttons[event.value]) {
      case final ApprovalChoice choice:
        if (await _approve(asked, choice) == _Reply.onlyForApp) {
          await _tell(
            asked.origin.target,
            whyNotHere(asked.prompt as ApprovalPrompt, _runtime.say),
          );
        }
      case final String answer:
        await _answer(asked, answer);
    }
  }

  /// A button from before a restart.
  Future<void> _closeOld(
    ButtonPressed event,
    String channel,
    String messageId,
  ) async {
    final target = DeliveryTarget(
      channel: channel,
      chatId: event.chat.id,
      threadId: event.chat.threadId,
    );
    try {
      await _outlets.run(
        target,
        (adapter, cancel) => adapter.closeQuestion(
          target,
          messageId,
          _runtime.say('This question is closed.'),
          cancel: cancel,
        ),
      );
    } on Exception catch (error) {
      _log.info('An old question stays: ${error.runtimeType}');
    }
  }

  /// Whether the next message of the sender in this chat is an answer.
  bool isWaitingFor(ChannelEvent event, {required String channel}) =>
      _clarifyFor(event, channel) != null;

  AskedPrompt? _clarifyFor(ChannelEvent event, String channel) => _open.values
      .where(
        (asked) =>
            asked.prompt is ClarifyPrompt &&
            asked.shown != null &&
            asked.isFor(event, channel) &&
            !asked.isNewerThan(event, isExact: _isInReach),
      )
      .firstOrNull;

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
    if (asked == null) return;
    asked.isAnsweredHere = true;
    await _runtime.interactions.answer(
      asked.prompt.id,
      const {},
      by: _principalOf(asked.origin),
    );
  }

  /// Answers the oldest approval of this chat; `/approve` and `/deny`. Returns
  /// what to say, or null when the sender may not approve here, who then must
  /// not learn that something waits.
  Future<String?> decide(
    MessageReceived message, {
    required String channel,
    required ApprovalChoice choice,
    required Principal by,
    String? code,
  }) async {
    if (!by.canApprove) return null;
    final asked = _open.values
        .where(
          (asked) =>
              asked.prompt is ApprovalPrompt &&
              asked.isFor(message, channel) &&
              !asked.isNewerThan(message),
        )
        .firstOrNull;
    if (asked == null) {
      return _runtime.say('Nothing waits for your permission.');
    }
    final prompt = asked.prompt as ApprovalPrompt;
    if (!prompt.choices.contains(choice)) {
      return _runtime.say(
        'This can only be allowed once. Answer with /approve or /deny.',
      );
    }
    if (_refusal(asked, prompt, choice, code) case final refusal?) {
      return refusal;
    }
    switch (await _approve(asked, choice)) {
      case _Reply.tooLate:
        return _runtime.say('It is too late for that.');
      case _Reply.onlyForApp:
        return whyNotHere(prompt, _runtime.say);
      case _Reply.taken:
        break;
    }
    // Several can wait, so say which one it was.
    final action = label(prompt.action, 100);
    return choice == ApprovalChoice.deny
        ? _runtime.say('Not allowed: {action}', {'action': action})
        : _runtime.say('Allowed: {action}', {'action': action});
  }

  /// What to say when a permission was written without the code it needs. An
  /// agent with the messenger of the user could have sent it, so it does not get
  /// many attempts.
  String? _refusal(
    AskedPrompt asked,
    ApprovalPrompt prompt,
    ApprovalChoice choice,
    String? code,
  ) {
    if (choice != ApprovalChoice.deny && prompt.goesOnInApp) {
      return goesOnInApp(_runtime.say);
    }
    if (choice != ApprovalChoice.deny && prompt.isDecidedOnPhone) {
      return onlyOnPhone(_runtime.say);
    }
    final needed = prompt.typedCode;
    if (needed == null ||
        prompt.isOnlyForApp ||
        choice == ApprovalChoice.deny) {
      return null;
    }
    final say = _runtime.say;
    if (asked.shown?.isText != true) {
      return say(
        'An agent is using a messenger on the phone, so only the buttons of the '
        'question count.',
      );
    }
    if (asked.wrongCodes >= _attempts) return onlyForApp(say);
    if (code == needed) return null;
    asked.wrongCodes++;
    return asked.wrongCodes >= _attempts
        ? onlyForApp(say)
        : say(
            'The number of the question is missing: /approve and the number.',
          );
  }

  static const int _attempts = 3;

  Future<_Reply> _approve(AskedPrompt asked, ApprovalChoice choice) async {
    final by = _principalOf(asked.origin);
    // Whoever is no longer an owner cannot use the buttons that are left.
    if (!by.canApprove) return _Reply.tooLate;
    asked.isAnsweredHere = true;
    try {
      final status = await _runtime.interactions.approve(
        asked.prompt.id,
        choice,
        by: by,
      );
      return status == AnswerStatus.resolved ? _Reply.taken : _Reply.tooLate;
    } on RuntimeRefusal catch (refusal) {
      if (refusal.reason != RefusalReason.permissionDenied) rethrow;
      // An agent took the screen after this was asked here.
      asked.isAnsweredHere = false;
      return _Reply.onlyForApp;
    }
  }

  /// False when it had no effect. Timers stand still while the phone sleeps, so
  /// a question can look open although its time is over.
  Future<bool> _answer(AskedPrompt asked, String answer) async {
    final questions = (asked.prompt as ClarifyPrompt).questions;
    asked.answers[asked.question!.id] = answer;
    asked.isAnsweredHere = true;
    if (asked.index + 1 == questions.length) {
      final status = await _runtime.interactions.answer(
        asked.prompt.id,
        asked.answers,
        by: _principalOf(asked.origin),
      );
      return status == AnswerStatus.resolved;
    }
    final shown = asked.shown;
    asked
      ..index += 1
      ..isAnsweredHere = false;
    if (shown != null) _finish(asked.origin.target, shown, answer);
    unawaited(_ask(asked));
    return true;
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
        PromptSettledBy.timeout => _runtime.say('Nobody answered in time.'),
        PromptSettledBy.stop ||
        PromptSettledBy.policy => _runtime.say('Not needed any more.'),
      },
    };
    _finish(asked.origin.target, shown, outcome);
    // Without buttons there is nothing to close, but whoever still thinks about
    // an answer must know that it is over.
    if (shown.isText &&
        !(asked.isAnsweredHere && event.by == PromptSettledBy.answer)) {
      unawaited(
        _tell(
          asked.origin.target,
          '${_runtime.say('The question is closed.')}\n$outcome',
        ),
      );
    }
  }

  void _finish(DeliveryTarget target, ShownQuestion shown, String outcome) {
    shown.outcome = outcome;
    for (final value in shown.buttons.keys) {
      if (_over.length >= _maxOver) _over.remove(_over.keys.first);
      _over[value] = (target, shown);
    }
    unawaited(_closeMessage(target, shown));
  }

  Future<void> _tell(DeliveryTarget target, String text) async {
    try {
      await _say(target, text);
    } on Exception catch (error) {
      _log.info('A word about a question was lost: ${error.runtimeType}');
    }
  }

  /// Shows the outcome in place of the buttons, once. Does nothing while the
  /// message is still on its way: [_ask] closes it then.
  Future<void> _closeMessage(DeliveryTarget target, ShownQuestion shown) async {
    final messageId = shown.messageId;
    if (messageId == null || shown.outcome == null || shown.isClosed) return;
    shown.isClosed = true;
    try {
      await _outlets.run(
        target,
        (adapter, cancel) => adapter.closeQuestion(
          target,
          messageId,
          '${shown.text}\n\n${shown.outcome}',
          cancel: cancel,
        ),
      );
    } on Exception catch (error) {
      // A tap on one of its buttons tries again.
      shown.isClosed = false;
      _log.info(
        'A question on ${target.channel} stays open: ${error.runtimeType}',
      );
    }
  }

  void close() {
    _open.clear();
    _over.clear();
  }
}

/// What became of an answer to an approval.
enum _Reply {
  taken,
  tooLate,

  /// It still waits, but no chat can allow it.
  onlyForApp,
}
