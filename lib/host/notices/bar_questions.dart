import 'dart:async';

import 'package:fc_client/fc_client.dart'
    show ApprovalAsk, ApprovalChoice, Ask, Fleet, Live, QuestionAsk, Trouble;
import 'package:fc_native/fc_native.dart'
    show
        NativeException,
        NativeScreen,
        ScreenQuestion,
        ScreenQuestionAnswered,
        ScreenQuestionButton,
        ScreenReply;
import 'package:logging/logging.dart';

import '../../app/navigation/place.dart';
import '../../app/needs_you.dart';
import 'ask_texts.dart';
import 'notice_maker.dart';

final Logger _log = Logger('host.bar');

/// Asks on the bar above the other apps while an agent of this phone operates
/// them, so that whoever holds the phone need not leave what the agent does
/// there. Only fingers reach the bar: agents neither see nor touch it.
///
/// It says and offers the same as the notification, which appears as well: what
/// has to be written is written there too. It always leads to the app for
/// everything else.
final class BarQuestions {
  BarQuestions(
    this._screen,
    this._maker, {
    required this._phoneId,
    required this._isForeground,
    required this._showsContent,
    required this._isLocked,
    required this._lead,
  });

  static const String _open = 'open';

  final NativeScreen _screen;
  final NoticeMaker _maker;
  final String _phoneId;
  final bool Function() _isForeground;
  final bool Function() _showsContent;
  final bool Function() _isLocked;

  /// Where the app shows itself when the user goes there.
  final void Function(Place place) _lead;

  Fleet? _fleet;
  Live<List<Need>>? _needs;
  final List<StreamSubscription<Object?>> _listening = [];

  /// What is on the bar, or was offered to it while there was none.
  Ask? _asked;

  /// The user has pressed a button, and the answer is on its way.
  String? _answered;

  /// What the user wrote to [_asked], and did not arrive.
  String _draft = '';
  String? _draftOf;

  /// One after the other: a question must not appear after it was taken back.
  Future<void> _last = Future.value();

  void attach(Fleet fleet, Live<List<Need>> needs) {
    _fleet = fleet;
    _needs = needs;
    _listening
      ..add(needs.changes.listen((_) => review()))
      ..add(
        _screen.events
            .where((event) => event is ScreenQuestionAnswered)
            .cast<ScreenQuestionAnswered>()
            .listen(
              (event) => unawaited(_take(event)),
              onError: (Object error) => _log.warning('No answers: $error'),
            ),
      );
    review();
  }

  /// Compares what the bar asks with what waits. In the app, the user sees it
  /// there.
  void review() {
    final waiting = [
      for (final need in _needs?.value ?? const <Need>[])
        if (need case AskNeed(:final ask) when ask.chat.machineId == _phoneId)
          ask,
    ];
    if (!waiting.any((ask) => ask.id == _answered)) _answered = null;
    final next = _isForeground()
        ? null
        : waiting.where((ask) => ask.id != _answered).firstOrNull;
    final before = _asked;
    if (next?.id == before?.id) return;
    _asked = next;
    if (next?.id != _draftOf) _draft = '';
    if (before != null) _then(() => _screen.hideQuestion(before.id));
    if (next != null) _then(() => _screen.showQuestion(_questionOf(next)));
  }

  void _then(Future<void> Function() call) {
    _last = _last.then((_) async {
      try {
        await call();
      } on NativeException catch (error) {
        // Mostly there is no bar, because nobody operates anything.
        _log.fine('Not on the bar: ${error.code.name}');
      }
    });
  }

  ScreenQuestion _questionOf(Ask ask) {
    final words = _maker.words;
    final chat = ask.chat;
    final agent = _maker.faces.of(chat.machineId, chat.agentId).name;
    final showsContent = _showsContent();
    final text = _maker.asks.textOf(ask, agent);
    final buttons = _maker.asks.buttonsOf(
      ask,
      showsContent: showsContent,
      isLocked: _isLocked(),
    );
    final reply = buttons
        .where((button) => !button.opensApp && button.replyHint != null)
        .firstOrNull;
    return ScreenQuestion(
      id: ask.id,
      title: showsContent ? text.title : words.noticeWaits(agent),
      text: showsContent ? text.body : '',
      buttons: [
        for (final button in buttons)
          if (!button.opensApp && button.replyHint == null)
            ScreenQuestionButton(
              id: button.id,
              label: button.label,
              opensApp: false,
            ),
        ScreenQuestionButton(
          id: _open,
          label: words.askScreenOpen,
          opensApp: true,
        ),
      ],
      reply: reply == null
          ? null
          : ScreenReply(
              id: reply.id,
              hint: words.askScreenAnswer,
              send: words.chatSendAnswer,
              draft: _draft,
            ),
    );
  }

  Future<void> _take(ScreenQuestionAnswered event) async {
    final ask = _asked;
    if (ask == null || ask.id != event.id) return;
    if (event.button == _open) return _lead(_maker.loadOfAsk(ask).place);
    // The lock can have been turned on since it was asked.
    if (_isLocked() && !NoticeButtons.isHarmless(event.button)) {
      return _again(ask, event.text);
    }
    _answered = ask.id;
    review();
    try {
      final machine = _fleet?.find(ask.chat.machineId);
      switch ((ask, event.button)) {
        case (final ApprovalAsk ask, NoticeButtons.allow):
          await machine?.decide(ask, ApprovalChoice.once);
        case (final ApprovalAsk ask, NoticeButtons.deny):
          await machine?.decide(ask, ApprovalChoice.deny);
        case (final QuestionAsk ask, final button):
          if (answersOf(ask, button, event.text) case final answers?) {
            await machine?.answer(ask, answers);
          }
        case (ApprovalAsk(), _):
          break;
      }
    } on Trouble catch (trouble) {
      _log.info('An answer did not arrive: ${trouble.kind.name}');
      _again(ask, event.text);
    }
  }

  /// Nothing came of the answer, so it is asked again, with what the user wrote.
  void _again(Ask ask, String? text) {
    _draft = text ?? '';
    _draftOf = ask.id;
    _answered = null;
    _asked = null;
    review();
  }

  void close() {
    for (final subscription in _listening) {
      unawaited(subscription.cancel());
    }
  }
}
