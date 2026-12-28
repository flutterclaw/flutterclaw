import 'dart:async';

import 'package:fc_client/fc_client.dart'
    show
        ApprovalAsk,
        ApprovalChoice,
        Ask,
        AskOutcome,
        ChatMessage,
        ChatRef,
        Fleet,
        LinkBlocked,
        Machine,
        NotSent,
        QuestionAsk,
        Queued,
        Sent,
        Trouble,
        Uncertain,
        UserMessage;
import 'package:fc_native/fc_native.dart'
    show NoticeEvent, NoticeOpened, NoticePressed, RunHidden;
import 'package:fc_runtime/fc_runtime.dart' show WorkLease;
import 'package:logging/logging.dart';

import '../../app/look/machines.dart';
import '../../app/navigation/place.dart';
import '../../app/services/lending_desk.dart';
import '../host_failure.dart';
import '../kept_events.dart';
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

  /// How long a machine may take to be reached.
  static const Duration patience = Duration(seconds: 20);

  /// A machine that was just reached tells right away what is open.
  static const Duration grace = Duration(seconds: 4);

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

  /// Whether the app asks who holds the phone before it opens. Nothing is allowed
  /// without that.
  final bool Function() _isLocked;
  final String _run;
  final Set<String> _busy = {};

  /// The receipts of all presses that came to this process.
  final Set<String> _taken = {};

  /// What went wrong was told under these names.
  final Set<String> _told = {};
  final Completer<(Fleet, LendingDesk)?> _attached = Completer();
  final Completer<void> _closed = Completer();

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
    if (event.buttonId == NoticeButtons.allow && _isLocked()) {
      // The notice is from before the lock was turned on. It comes back with a
      // button that opens the app, where the request waits.
      _board.forget(event.id);
      _needs
        ..answering(what)
        ..notAnswered(what);
      opened.add(load.place);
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
      if (await _do(event, load, what, fleet, lending)) {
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
      await _send(machine, chat, text, what, load, event.receipt);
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
    final ask = await _find(machine, askId);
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

  /// The request as the machine knows it now. Null when it does not say in time
  /// that it has it.
  Future<Ask?> _find(Machine machine, String askId) async {
    Ask? look() {
      for (final ask in machine.asks.value) {
        if (ask.id == askId) return ask;
      }
      return null;
    }

    if (look() case final ask?) {
      if (machine.link.value.isUp) return ask;
    }
    final done = Completer<Ask?>();
    void finish(Ask? ask) {
      if (!done.isCompleted) done.complete(ask);
    }

    Timer? soon;
    void check() {
      final link = machine.link.value;
      if (link is LinkBlocked) return finish(null);
      if (!link.isUp) return;
      if (look() case final ask?) return finish(ask);
      soon ??= Timer(grace, () => finish(look()));
    }

    final late = Timer(patience, () => finish(null));
    final watching = [
      machine.asks.changes.listen((_) => check()),
      machine.link.changes.listen((_) => check()),
    ];
    unawaited(_closed.future.then((_) => finish(null)));
    if (!machine.link.value.isUp) machine.retry();
    check();
    try {
      return await done.future;
    } finally {
      soon?.cancel();
      late.cancel();
      for (final subscription in watching) {
        unawaited(subscription.cancel());
      }
    }
  }

  /// The message is on disk as soon as it is given to the chat, and is sent even
  /// when this process dies. Waiting only helps it on its way.
  Future<void> _send(
    Machine machine,
    ChatRef chat,
    String text,
    String what,
    NoticeLoad load,
    String receipt,
  ) async {
    if (!machine.link.value.isUp) machine.retry();
    final handle = machine.openChat(chat.agentId, chat.chatId);
    final done = Completer<bool>();
    final late = Timer(patience, () {
      if (!done.isCompleted) done.complete(false);
    });
    unawaited(
      _closed.future.then((_) {
        if (!done.isCompleted) done.complete(true);
      }),
    );
    try {
      final id = handle.send(ChatMessage(text: text));
      // It must not be said twice, whatever happens now.
      await _confirm(receipt);
      void check() {
        if (done.isCompleted) return;
        for (final item in handle.timeline.value.items.reversed) {
          if (item is! UserMessage || item.id != id) continue;
          switch (item.send) {
            case Sent() || Queued():
              done.complete(true);
            case NotSent(:final trouble):
              done.completeError(trouble);
            case Uncertain():
              done.complete(false);
            default:
          }
          return;
        }
      }

      final watching = handle.timeline.changes.listen((_) => check());
      check();
      _onSent(chat);
      try {
        if (!await done.future) {
          _tell(what, load, _maker.words.noticeNotSentText);
        }
      } finally {
        unawaited(watching.cancel());
      }
    } finally {
      late.cancel();
      handle.close();
    }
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
