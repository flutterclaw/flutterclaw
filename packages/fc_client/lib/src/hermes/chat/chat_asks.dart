import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart' as hermes;

import '../../api/asks.dart';
import '../../api/chat.dart';
import '../../api/timeline.dart';
import '../../asks/given_answers.dart';
import '../../timeline/same_item.dart';
import '../../timeline/timeline_book.dart';
import '../asks/ask_values.dart';

/// The approvals and questions of a chat, in the places where they came up.
///
/// One request can come as an event, in a snapshot and as a request on the
/// socket. It is one item all the same, which stays with its outcome.
final class ChatAsks {
  ChatAsks(
    this._book,
    this._given, {
    required this._chatRef,
    required this._findRequest,
    required this._clock,
    required this._onChanged,
  }) {
    _answers = _given.changes.listen((askId) {
      if (_update(askId)) _onChanged();
    });
  }

  /// A turn that is stopped takes its requests away at about the same time.
  static const Duration _atOnce = Duration(seconds: 3);

  final TimelineBook _book;

  /// What was answered on this phone, whether in this chat or not.
  final GivenAnswers _given;
  final ChatRef Function() _chatRef;
  final hermes.ServerRequest? Function(String id) _findRequest;
  final Clock _clock;
  final void Function() _onChanged;
  late final StreamSubscription<String> _answers;

  /// Requests on the socket by the id of what they ask.
  final Map<String, ({Ask ask, hermes.ServerRequest request})> _requests = {};

  /// How requests ended, as the machine tells it.
  final Map<String, ({AskState state, _Word word})> _ended = {};

  /// Applies an event. Returns whether anything changed.
  bool take(hermes.HermesFrame frame) {
    switch (frame.event) {
      case hermes.ApprovalRequestEvent(:final prompt):
        return _show(askOf(prompt, _chatRef()));
      case hermes.ClarifyRequestEvent(:final prompt):
        return _show(askOf(prompt, _chatRef()));
      case hermes.SessionRequestEvent(:final requestId):
        final request = _findRequest(requestId);
        return request != null && takeRequest(request);
      case hermes.PromptSettledEvent(:final promptId):
        return _endUnexplained(promptId, wasMissed: frame.isReplayed);
      case hermes.ApprovalCancelledEvent(:final promptIds, :final reason):
        final over = AskOver(wasWithdrawn: !_isTimeout(reason));
        return _endAll(promptIds, over);
      case hermes.RequestCancelEvent(:final requestId, :final reason):
        final id = _requests.entries
            .where((entry) => entry.value.request.id == requestId)
            .firstOrNull
            ?.key;
        if (id == null) return false;
        _requests.remove(id);
        final isAnswered = reason == 'resolved';
        return _end(
          id,
          isAnswered
              ? _answeredElsewhere
              : AskOver(wasWithdrawn: !_isTimeout(reason)),
          _Word.reason,
        );
      case hermes.MessageCompleteEvent(status: hermes.TurnStatus.interrupted)
          when !frame.isReplayed:
        return _endStopped();
      default:
        return false;
    }
  }

  AskState get _answeredElsewhere => AskAnswered(by: '', at: _clock.now());

  static bool _isTimeout(String reason) =>
      const {'timeout', 'timed_out', 'expired', 'deadline'}.contains(reason);

  /// The machine only says that a request is over. While that was missed, any
  /// reason is possible.
  bool _endUnexplained(String askId, {required bool wasMissed}) {
    final item = _book.asks[askId];
    if (item == null) return false;
    return _end(
      askId,
      hasExpired(item.ask, _clock.now())
          ? AskOver(wasWithdrawn: wasMissed)
          : _answeredElsewhere,
      _Word.over,
    );
  }

  /// The turn was stopped: what has ended just now was not answered.
  bool _endStopped() {
    final since = _clock.now().subtract(_atOnce);
    return _endAll([
      for (final MapEntry(key: id, value: (:state, :word)) in _ended.entries)
        if (state case AskAnswered(:final at?)
            when word == _Word.over && at.isAfter(since))
          id,
    ], const AskOver(wasWithdrawn: true));
  }

  bool _endAll(List<String> askIds, AskState how) =>
      [for (final id in askIds) _end(id, how, _Word.reason)].contains(true);

  /// Takes over what the machine waits for now. Whatever else is open was
  /// settled while nobody here listened.
  bool takeOpen(List<hermes.HermesPrompt> prompts) {
    var changed = false;
    for (final prompt in prompts) {
      if (_show(askOf(prompt, _chatRef()))) changed = true;
    }
    _requests.removeWhere((_, asked) => !asked.request.isOpen);
    for (final (:ask, request: _) in _requests.values) {
      if (_show(ask)) changed = true;
    }
    final open = {
      for (final prompt in prompts) prompt.promptId,
      ..._requests.keys,
    };
    for (final item in _book.asks.open) {
      final id = item.ask.id;
      if (!open.contains(id) && _endUnseen(id)) changed = true;
    }
    return changed;
  }

  bool _endUnseen(String askId) =>
      _end(askId, const AskOver(wasWithdrawn: true), _Word.none);

  /// Shows a [request] on the socket. Returns whether anything changed.
  bool takeRequest(hermes.ServerRequest request) {
    if (!request.isOpen) return false;
    final chat = _chatRef();
    final ask = switch (request.prompt) {
      null when request.method == 'sudo' || request.method == 'secret' =>
        secretAskOf(request, chat),
      null => null,
      final prompt => askOf(prompt, chat),
    };
    if (ask == null) return false;
    if (!identical(_requests[ask.id]?.request, request)) {
      _requests[ask.id] = (ask: ask, request: request);
      unawaited(
        request.settled.then((outcome) {
          if (outcome == hermes.ServerRequestOutcome.answered) return;
          // The reason follows, unless this was missed.
          if (_endUnseen(ask.id)) _onChanged();
        }),
      );
    }
    return _show(ask);
  }

  bool _show(Ask ask) =>
      _book.asks[ask.id] == null && _book.showAsk(ask, state: _stateOf(ask.id));

  bool _end(String askId, AskState how, _Word word) {
    final known = _ended[askId];
    if (known == null || known.word.index < word.index) {
      _ended[askId] = (state: how, word: word);
    }
    return _update(askId);
  }

  bool _update(String askId) {
    final item = _book.asks[askId];
    if (item == null) return false;
    final state = _stateOf(askId);
    return !isSameAskState(item.state, state) &&
        _book.showAsk(item.ask, state: state);
  }

  AskState _stateOf(String askId) =>
      _given.stateOf(askId, ended: _ended[askId]?.state);

  void close() => unawaited(_answers.cancel());
}

/// How much the machine has said about the end of a request. Often the reason
/// comes last.
enum _Word { none, over, reason }
