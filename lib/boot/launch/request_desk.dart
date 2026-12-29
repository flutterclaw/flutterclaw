import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_native/fc_native.dart'
    show
        NativeException,
        NativeRequest,
        NativeRequestKind,
        NativeRequestOutcome,
        NativeSystem;
import 'package:fc_runtime/fc_runtime.dart' show WorkLease;
import 'package:logging/logging.dart';

import '../../device/error_kind.dart';
import '../../host/host_failure.dart';
import '../../words/words.dart';
import 'agent_finder.dart';

final Logger _log = Logger('app.requests');

/// Does what the user asks of the assistant of the phone or in a shortcut,
/// without the app being opened. The system waits only for some seconds: a quick
/// answer is said, and everything else goes on and is found in the chat.
final class RequestDesk {
  RequestDesk(
    this._system, {
    required this._fleet,
    required this._finder,
    required this._isLocked,
    required this._hold,
    required this._words,
    required this._onSent,
  });

  /// Before the system gives up, so that our words are still heard.
  static const Duration reserve = Duration(seconds: 2);

  /// What the assistant reads aloud. The whole answer is in the chat.
  static const int mostLetters = 1200;

  final NativeSystem _system;
  final Fleet _fleet;
  final AgentFinder _finder;

  /// Whoever cannot open the app cannot have its agents read aloud what is in it
  /// either. A routine tells nothing, so it can be started.
  final bool Function() _isLocked;

  /// Keeps the app alive until the agent has a lease of its own.
  final Future<WorkLease> Function(Duration atMost) _hold;
  final Words Function() _words;

  /// The user waits for an answer in this chat.
  final void Function(ChatRef chat) _onSent;

  Future<void> take(NativeRequest request) async {
    final time = Duration(seconds: request.secondsLeft);
    final left = time > reserve * 2 ? time - reserve : time ~/ 2;
    final watch = Stopwatch()..start();
    WorkLease? lease;
    try {
      lease = await _hold(const Duration(seconds: 25));
    } on HostFailure catch (error) {
      _log.info('A request without a lease: $error');
    }
    _Answer answer;
    try {
      Duration rest() => left - watch.elapsed;
      answer = await switch (request.kind) {
        NativeRequestKind.ask => _ask(request, rest),
        NativeRequestKind.runRoutine => _runRoutine(request, rest),
      };
    } on Trouble catch (trouble) {
      _log.info('A request failed: ${trouble.kind.name}');
      answer = (NativeRequestOutcome.failed, _words().bootNotReached);
    } on TimeoutException {
      answer = (NativeRequestOutcome.failed, _words().bootNotReached);
    } on Object catch (error, stack) {
      // Somebody waits for an answer, whatever happened.
      _log.severe('A request failed: ${kindOf(error)}', null, stack);
      answer = (NativeRequestOutcome.failed, _words().bootNotReached);
    }
    try {
      final (outcome, text) = answer;
      await _system.answerRequest(request.id, outcome, text);
    } on NativeException catch (error) {
      _log.info('Nobody waits for the answer: ${error.code.name}');
    }
    await lease?.release();
  }

  Future<_Answer> _ask(NativeRequest request, Duration Function() rest) async {
    if (_isLocked()) {
      return (NativeRequestOutcome.failed, _words().bootLocked);
    }
    final agent = await _finder.find(request.agentId, atMost: rest());
    final machine = agent == null ? null : _fleet.find(agent.machineId);
    if (agent == null || machine == null) {
      return (NativeRequestOutcome.failed, _words().bootNoAgent);
    }
    final handle = machine.newChat(agent.id);
    try {
      handle.send(ChatMessage(text: request.text));
      final answer = Completer<_Answer>();
      void look(Timeline timeline) {
        if (answer.isCompleted) return;
        if (_answerIn(timeline, agent) case final found?) {
          answer.complete(found);
        }
      }

      final listening = handle.timeline.changes.listen(look);
      look(handle.timeline.value);
      // The system part of the app says that it is still working.
      const goesOn = (NativeRequestOutcome.continues, '');
      var found = await answer.future.timeout(rest(), onTimeout: () => goesOn);
      unawaited(listening.cancel());
      // Closed while the agent was working.
      if (_isLocked() && found.$1 == NativeRequestOutcome.done) found = goesOn;
      if (found.$1 == NativeRequestOutcome.continues) {
        if (handle.details.value.ref case final chat?) _onSent(chat);
      }
      return found;
    } finally {
      handle.close();
    }
  }

  _Answer? _answerIn(Timeline timeline, AgentSummary agent) {
    for (final item in timeline.items.reversed) {
      switch (item) {
        case AgentReply(isLive: false, end: ReplyEnd.complete, :final text)
            when text.trim().isNotEmpty:
          return (NativeRequestOutcome.done, _short(text.trim()));
        // What went wrong is explained in the app.
        case ChatFailure():
        case UserMessage(send: NotSent()):
          return (NativeRequestOutcome.failed, _words().bootNotReached);
        case AskItem(state: AskOpen()):
          return (
            NativeRequestOutcome.continues,
            _words().bootNeedsAnswer(agent.name),
          );
        default:
      }
    }
    return null;
  }

  static String _short(String text) => text.length <= mostLetters
      ? text
      : '${text.substring(0, mostLetters).trimRight()}…';

  Future<_Answer> _runRoutine(
    NativeRequest request,
    Duration Function() rest,
  ) async {
    final name = request.routineId ?? '';
    final slash = name.indexOf('/');
    final machine = slash < 0 ? null : _fleet.find(name.substring(0, slash));
    final book = machine?.routines;
    if (machine == null || book == null) {
      return (NativeRequestOutcome.failed, _words().bootNoRoutine);
    }
    await _connected(machine).timeout(rest());
    await book.refresh().timeout(rest());
    final id = name.substring(slash + 1);
    for (final routine in book.all.value) {
      if (routine.id != id) continue;
      await book.run(routine).timeout(rest());
      return (NativeRequestOutcome.continues, _words().bootRoutineRuns);
    }
    return (NativeRequestOutcome.failed, _words().bootNoRoutine);
  }

  static Future<void> _connected(Machine machine) async {
    if (machine.link.value.isUp) return;
    machine.retry();
    await machine.link.changes.firstWhere((link) => link.isUp);
  }
}

typedef _Answer = (NativeRequestOutcome, String);
