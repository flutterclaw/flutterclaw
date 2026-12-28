import 'dart:async';

import 'package:fc_client/fc_client.dart'
    show
        ApprovalAsk,
        ApprovalChoice,
        AskOutcome,
        ChatRef,
        Fleet,
        Machine,
        QuestionAsk,
        Trouble;
import 'package:fc_native/fc_native.dart'
    show NoticeEvent, NoticeOpened, NoticePressed, RunHidden;
import 'package:fc_runtime/fc_runtime.dart' show WorkLease;
import 'package:logging/logging.dart';

import '../../app/look/machines.dart';
import '../../app/navigation/place.dart';
import '../../app/services/lending_desk.dart';
import '../host_failure.dart';
import '../kept_events.dart';
import 'answer_delivery.dart';
import 'ask_texts.dart';
import 'need_notices.dart';
import 'notice_board.dart';
import 'notice_load.dart';
import 'notice_maker.dart';

final Logger _log = Logger('host.answers');

/// Does what the user has chosen in a notification, without the app being
/// opened. Often the app has just been started for it, and the machine has to be
/// reached first.
final class AnswerDesk {
  AnswerDesk({
    required this._board,
    required this._needs,
    required this._maker,
    required this._hold,
    required this._stop,
    required this._onSent,
    required this._onRunHidden,
    required this._confirm,
    required this._isLocked,
    required this._run,
  });

  /// How long the phone is kept awake for an answer. iOS gives half a minute.
  static const Duration most = Duration(seconds: 25);

  final NoticeBoard _board;
  final NeedNotices _needs;
  final NoticeMaker _maker;
  final Future<WorkLease> Function(Duration atMost) _hold;
  final Future<void> Function(ChatRef chat) _stop;

  /// The user has written to an agent, and will want to hear the answer.
  final void Function(ChatRef chat) _onSent;
  final void Function(String runId) _onRunHidden;

  /// Until then the phone gives the press with this receipt to the next process.
  final Future<void> Function(String receipt) _confirm;

  /// Whether the app asks who holds the phone before it opens. Nobody else may
  /// say anything to an agent.
  final bool Function() _isLocked;
  final String _run;
  final Set<String> _busy = {};

  /// The receipts of all presses that came to this process.
  final Set<String> _taken = {};

  /// What went wrong was told under these names.
  final Set<String> _told = {};
  final Completer<(Fleet, LendingDesk)?> _attached = Completer();
  final Completer<void> _closed = Completer();
  late final AnswerDelivery _delivery = AnswerDelivery(closed: _closed.future);

  /// Where a tap leads. Only the last one is kept until the app is there.
  final KeptEvents<Place> opened = KeptEvents(capacity: 1);

  void attach(Fleet fleet, LendingDesk lending) {
    if (!_attached.isCompleted) _attached.complete((fleet, lending));
  }

  void take(NoticeEvent event) {
    switch (event) {
      case NoticeOpened(:final id, :final payload):
        _board.forget(id);
        opened.add(NoticeLoad.decode(payload).place);
      case NoticePressed(:final receipt):
        if (_taken.add(receipt)) unawaited(_press(event));
      case RunHidden(:final id):
        _onRunHidden(id);
    }
  }

  void close() {
    if (!_closed.isCompleted) _closed.complete();
    if (!_attached.isCompleted) _attached.complete(null);
    opened.close();
  }

  Future<void> _press(NoticePressed event) async {
    final load = NoticeLoad.decode(event.payload);
    // The same request can be shown twice, and people press twice.
    final what = switch (load) {
      NoticeLoad(:final machineId?, :final askId?) => NoticeMaker.idOfAsk(
        machineId,
        askId,
      ),
      _ => event.id,
    };
    final mustWait = _isLocked() && !NoticeButtons.isHarmless(event.buttonId);
    if (mustWait && event.text == null) {
      _leadIn(event, load, what);
      return _confirm(event.receipt);
    }
    if (event.buttonId != NoticeButtons.reply || load.askId != null) {
      if (!_busy.add(what)) return _confirm(event.receipt);
    }
    _board.forget(event.id);
    if (load.askId != null || load.lendingId != null) _needs.answering(what);
    WorkLease? lease;
    try {
      lease = await _hold(most);
    } on HostFailure catch (error) {
      _log.info('Answering without a lease: $error');
    }
    try {
      final parts = await Future.any([
        _attached.future,
        _closed.future.then((_) => null),
      ]);
      if (parts == null) return;
      final (fleet, lending) = parts;
      if (mustWait) {
        _keep(event, load, what, fleet);
        await _confirm(event.receipt);
      } else if (await _do(event, load, what, fleet, lending)) {
        await _confirm(event.receipt);
      }
    } on Trouble catch (trouble) {
      _log.info('An answer did not arrive: ${trouble.kind.name}');
      _needs.notAnswered(what);
      _tell(what, load, _maker.words.noticeNotDoneText);
      await _confirm(event.receipt);
    } finally {
      _busy.remove(what);
      await _board.settled;
      await lease?.release();
    }
  }

  /// The notice is from before the lock was turned on, or from an earlier
  /// process: today its button would open the app. So nothing is decided, and what
  /// waits is where the button leads.
  void _leadIn(NoticePressed event, NoticeLoad load, String what) {
    _board.forget(event.id);
    if (load.askId == null) {
      _board.dismiss(event.id);
    } else {
      // It comes back with the right button.
      _needs
        ..answering(what)
        ..notAnswered(what);
    }
    opened.add(load.place);
  }

  /// The same for one in which something was typed. That is not sent, and not
  /// lost either.
  void _keep(NoticePressed event, NoticeLoad load, String what, Fleet fleet) {
    final text = event.text?.trim() ?? '';
    if (load.chat case final chat? when text.isNotEmpty) {
      final machine = fleet.find(chat.machineId);
      if (machine == null) {
        _tellLate(what, load);
      } else {
        _delivery.keep(machine, chat, text);
        final words = _maker.words;
        _tell(what, load, words.noticeKeptText, title: words.noticeKept);
      }
    }
    _leadIn(event, load, what);
  }

  /// False when the app was closed before anything could be done.
  Future<bool> _do(
    NoticePressed event,
    NoticeLoad load,
    String what,
    Fleet fleet,
    LendingDesk lending,
  ) async {
    if (load.lendingId case final id?) {
      // Only *refuse* is offered, and an old request is refused already.
      if (load.run != _run) return true;
      for (final open in lending.requests.value) {
        if (open.id == id) open.answer(LendingAnswer.refuse);
      }
      return true;
    }
    if (load.askId case final askId?) {
      final machine = fleet.find(load.machineId ?? '');
      if (machine != null) return _answer(event, load, what, machine, askId);
      _tellLate(what, load);
      return true;
    }
    final chat = load.chat;
    if (chat == null) return true;
    if (event.buttonId == NoticeButtons.stop) {
      await _stop(chat);
      return true;
    }
    final text = event.text?.trim() ?? '';
    // Android leaves the notice there, with the text and without buttons.
    _board.dismiss(event.id);
    if (event.buttonId != NoticeButtons.reply || text.isEmpty) return true;
    final machine = fleet.find(chat.machineId);
    if (machine == null) {
      _tellLate(what, load);
    } else {
      final hasArrived = await _delivery.send(
        machine,
        chat,
        text,
        onKept: () async {
          // It must not be said twice, whatever happens now.
          await _confirm(event.receipt);
          _onSent(chat);
        },
      );
      if (!hasArrived) _tell(what, load, _maker.words.noticeNotSentText);
    }
    return true;
  }

  Future<bool> _answer(
    NoticePressed event,
    NoticeLoad load,
    String what,
    Machine machine,
    String askId,
  ) async {
    _board.dismiss(what);
    final ask = await _delivery.find(machine, askId);
    if (ask == null) {
      if (_closed.isCompleted) return false;
      if (machine.link.value.isUp) {
        _tellLate(what, load);
      } else {
        _needs.notAnswered(what);
        _tell(
          what,
          load,
          _maker.words.askOffline(machine.nameFor(_maker.words)),
        );
      }
      return true;
    }
    final outcome = switch ((ask, event.buttonId)) {
      (final ApprovalAsk ask, NoticeButtons.allow) => await machine.decide(
        ask,
        ApprovalChoice.once,
      ),
      (final ApprovalAsk ask, NoticeButtons.deny) => await machine.decide(
        ask,
        ApprovalChoice.deny,
      ),
      (final QuestionAsk ask, final button) => switch (_answerOf(
        ask,
        button,
        event.text,
      )) {
        null => null,
        final answers => await machine.answer(ask, answers),
      },
      _ => null,
    };
    switch (outcome) {
      case AskOutcome.accepted:
        break;
      case AskOutcome.tooLate:
        _tellLate(what, load);
      case null:
        _needs.notAnswered(what);
    }
    return true;
  }

  static Map<String, List<String>>? _answerOf(
    QuestionAsk ask,
    String button,
    String? text,
  ) {
    if (ask.questions case [final question]) {
      final written = text?.trim() ?? '';
      if (button == NoticeButtons.reply && written.isNotEmpty) {
        return {
          question.id: [written],
        };
      }
      if (button.startsWith(NoticeButtons.choice)) {
        final index = int.tryParse(
          button.substring(NoticeButtons.choice.length),
        );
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

  void _tellLate(String what, NoticeLoad load) => _tell(
    what,
    load,
    _maker.words.askTooLate,
    title: _maker.words.noticeNotNeeded,
    isSilent: true,
  );

  void _tell(
    String what,
    NoticeLoad load,
    String text, {
    String? title,
    bool isSilent = false,
  }) {
    final notice = _maker.ofTrouble(
      what,
      load,
      title ?? _maker.words.noticeNotDone,
      text,
      isSilent: isSilent,
    );
    _told.add(notice.id);
    _board.show(notice);
  }

  /// The user is in the app, and sees there how things are.
  void userCame() {
    _told
      ..forEach(_board.dismiss)
      ..clear();
  }
}
