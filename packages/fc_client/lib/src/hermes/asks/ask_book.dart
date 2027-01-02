import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart' as hermes;
import 'package:logging/logging.dart';

import '../../api/asks.dart';
import '../../api/chat.dart';
import '../../api/live.dart';
import '../../api/timeline.dart';
import '../../asks/given_answers.dart';
import '../line.dart';
import '../session_leases.dart';
import 'ask_activity.dart';
import 'ask_fates.dart';
import 'ask_values.dart';

/// Every approval and question of one server that waits for the user, whether
/// its chat is open or not.
///
/// The requests of open sessions arrive on their own. A session that nobody
/// has open is opened, without its messages, while the server says that it
/// waits; see [setWaiting]. Both ways feed one table keyed by the prompt id, so
/// a request is never listed twice.
final class AskBook {
  AskBook({
    required this._line,
    required this._chatRefOf,
    required this._onSessionsChanged,
    Clock clock = const SystemClock(),
  }) : given = GivenAnswers(clock),
       _fates = AskFates(clock),
       _activity = AskActivity(_line, clock) {
    _frames = _line.connection.frames.listen(_receive);
    _requests = _line.connection.serverRequests.listen(_receiveRequest);
    _line.connection.openServerRequests.forEach(_receiveRequest);
  }

  static final Logger _log = Logger('fc.client.hermes.asks');

  /// More sessions that wait at once are followed only as far as this.
  static const int maxFollowed = 16;

  final HermesLine _line;
  final ChatRef Function(String sessionId) _chatRefOf;

  /// Called with the sessions whose need for an answer may have changed.
  final void Function(Set<String> sessionIds) _onSessionsChanged;

  /// The chats show from here what was answered in another place of the app.
  final GivenAnswers given;

  final AskFates _fates;
  final AskActivity _activity;
  final Map<String, _Entry> _entries = {};

  /// Sessions the server reports as waiting, by profile.
  final Map<String, Set<String>> _waiting = {};
  final Map<String, SessionLease> _followed = {};
  final LiveValue<List<Ask>> _asks = LiveValue(const []);
  late final StreamSubscription<hermes.HermesFrame> _frames;
  late final StreamSubscription<hermes.ServerRequest> _requests;
  int _arrivals = 0;

  /// Oldest first.
  Live<List<Ask>> get all => _asks;

  /// See `Machine.fateOf`.
  AskState? fateOf(Ask ask) {
    if (_entries.containsKey(ask.id)) return null;
    return switch (given.stateOf(ask.id, ended: _fates[ask.id])) {
      AskOpen() || AskAnswering() => null,
      final state => state,
    };
  }

  bool needsAnswer(String sessionId) =>
      _entries.values.any((e) => e.sessionId == sessionId) ||
      _waiting.values.any((ids) => ids.contains(sessionId));

  /// Takes over which sessions of [profile] wait for the user, as the server
  /// lists them, and follows those nobody follows yet.
  void setWaiting(String profile, Set<String> sessionIds) {
    final before = _waiting[profile] ?? const <String>{};
    if (sessionIds.isEmpty) {
      _waiting.remove(profile);
    } else {
      _waiting[profile] = sessionIds;
    }
    final changed = {
      ...before.difference(sessionIds),
      ...sessionIds.difference(before),
    };
    for (final id in sessionIds) {
      _follow(id, profile);
    }
    _removeSettled(profile, sessionIds);
    _letGo();
    if (changed.isNotEmpty) _onSessionsChanged(changed);
  }

  /// Takes away requests that were answered elsewhere while nobody here
  /// followed their session. Those that are followed say it themselves.
  void _removeSettled(String profile, Set<String> waiting) {
    final settled = [
      for (final entry in _entries.values)
        if (entry.profile == profile &&
            entry.request == null &&
            !waiting.contains(entry.sessionId) &&
            !_line.leases.isHeld(entry.sessionId))
          entry.ask.id,
    ];
    settled.forEach(_remove);
  }

  /// The connection is gone: what the server lists is not known any more.
  /// Requests stay, because the next connection says which are still open.
  void connectionLost() {
    final unknown = {for (final ids in _waiting.values) ...ids};
    _waiting.clear();
    _letGo();
    if (unknown.isNotEmpty) _onSessionsChanged(unknown);
  }

  /// Follows again what the book still shows after a reconnect.
  void reconnected() {
    for (final entry in _entries.values) {
      _follow(entry.sessionId, entry.profile);
    }
  }

  Future<AskOutcome> decide(ApprovalAsk ask, ApprovalChoice choice) async {
    _line.requireConnected();
    return given.decide(ask, choice, () async {
      final entry = _entries[ask.id];
      if (entry?.prompt case final hermes.ApprovalPrompt prompt) {
        return _send(
          entry!,
          () => _line.gateway.prompts.answerApproval(
            prompt,
            hermesChoiceOf(choice),
          ),
        );
      }
      return AskOutcome.tooLate;
    });
  }

  void answering(QuestionAsk ask) {
    if (_entries[ask.id]?.prompt case final hermes.ClarifyPrompt prompt) {
      _activity.report(prompt);
    }
  }

  Future<AskOutcome> answer(
    QuestionAsk ask,
    Map<String, List<String>>? answers,
  ) async {
    _line.requireConnected();
    return given.answer(ask, answers, () async {
      final entry = _entries[ask.id];
      if (entry == null) return AskOutcome.tooLate;
      if (entry.prompt case final hermes.ClarifyPrompt prompt) {
        return _send(
          entry,
          () => _line.gateway.prompts.answerClarify(
            prompt,
            clarifyAnswersOf(prompt, answers),
          ),
        );
      }
      final request = entry.request;
      if (request == null || !request.isOpen) return AskOutcome.tooLate;
      request.answerValue(answers?[secretQuestionId]?.firstOrNull ?? '');
      _remove(ask.id);
      return AskOutcome.accepted;
    });
  }

  Future<AskOutcome> _send(_Entry entry, Future<bool> Function() send) async {
    // The server takes an answer only from a client that follows the session.
    final lease = entry.request == null
        ? _line.leases.hold(entry.sessionId, profile: entry.profile)
        : null;
    try {
      return await _line.attempt(() async {
        try {
          if (lease != null) await lease.snapshot;
          final accepted = await send();
          _remove(entry.ask.id);
          return accepted ? AskOutcome.accepted : AskOutcome.tooLate;
        } on RpcError catch (error) {
          if (!_isOver(error.reason)) rethrow;
          _remove(entry.ask.id);
          return AskOutcome.tooLate;
        }
      });
    } finally {
      lease?.release();
    }
  }

  static bool _isOver(String? reason) => const {
    'stale_generation',
    'already_resolved',
    'unknown_prompt',
    'not_found',
  }.contains(reason);

  void _receive(hermes.HermesFrame frame) {
    switch (frame.event) {
      case hermes.ApprovalRequestEvent(:final prompt):
        _addPrompt(prompt, frame.sessionId);
      case hermes.ClarifyRequestEvent(:final prompt):
        _addPrompt(prompt, frame.sessionId);
      case final hermes.PromptSettledEvent event:
        _gone(event.promptId);
        _fates.settled(event);
      case hermes.ApprovalCancelledEvent(:final promptIds, :final reason):
        for (final id in promptIds) {
          _gone(id);
          _fates.cancelled(id, reason);
        }
      case hermes.RequestCancelEvent(:final requestId, :final reason):
        final id = _entries.entries
            .where((entry) => entry.value.request?.id == requestId)
            .firstOrNull
            ?.key;
        if (id != null) _gone(id);
        _fates.requestCancelled(requestId, reason);
      case hermes.MessageCompleteEvent(status: hermes.TurnStatus.interrupted):
        _fates.stopped(frame.sessionId);
      case hermes.SessionSnapshotEvent(:final snapshot):
        _takeSnapshot(snapshot);
      case hermes.SessionUnavailableEvent():
        _removeSession(frame.sessionId);
      default:
    }
  }

  /// A snapshot names every prompt that is open, so the others are over.
  void _takeSnapshot(hermes.HermesSnapshot snapshot) {
    final open = {for (final prompt in snapshot.prompts) prompt.promptId};
    final gone = [
      for (final entry in _entries.values)
        if (entry.sessionId == snapshot.sessionId &&
            entry.request == null &&
            !open.contains(entry.ask.id))
          entry.ask.id,
    ];
    gone.forEach(_remove);
    for (final prompt in snapshot.prompts) {
      _addPrompt(prompt, snapshot.sessionId);
    }
  }

  void _addPrompt(hermes.HermesPrompt prompt, String sessionId) {
    final known = _entries[prompt.promptId];
    // A request on the socket is the better way to answer the same prompt.
    if (known?.request != null) return;
    final chat = _chatRefOf(sessionId);
    _put(
      _Entry(
        ask: askOf(prompt, chat),
        sessionId: sessionId,
        profile: chat.agentId,
        arrival: known?.arrival ?? ++_arrivals,
        prompt: prompt,
      ),
    );
  }

  void _receiveRequest(hermes.ServerRequest request) {
    final sessionId = request.sessionId;
    final chat = _chatRefOf(sessionId);
    final prompt = request.prompt;
    final ask = switch (prompt) {
      null when request.method == 'sudo' || request.method == 'secret' =>
        secretAskOf(request, chat),
      null => null,
      _ => askOf(prompt, chat),
    };
    if (ask == null) return;
    final known = _entries[ask.id];
    _put(
      _Entry(
        ask: ask,
        sessionId: sessionId,
        profile: chat.agentId,
        arrival: known?.arrival ?? ++_arrivals,
        prompt: prompt,
        request: request,
      ),
    );
    unawaited(
      request.settled.then((_) {
        if (identical(_entries[ask.id]?.request, request)) _gone(ask.id);
      }),
    );
  }

  void _put(_Entry entry) {
    final known = _entries[entry.ask.id];
    _entries[entry.ask.id] = entry;
    _publish();
    if (known != null) return;
    // Whoever has the chat open may close it before the answer.
    _follow(entry.sessionId, entry.profile);
    _onSessionsChanged({entry.sessionId});
  }

  /// The server does not wait for an answer to [id] any more.
  void _gone(String id) {
    final entry = _entries[id];
    if (entry == null) return;
    _fates.gone(
      entry.ask,
      sessionId: entry.sessionId,
      requestId: entry.request?.id,
    );
    _remove(id);
  }

  void _remove(String id) {
    final entry = _entries.remove(id);
    if (entry == null) return;
    _publish();
    _letGo();
    _onSessionsChanged({entry.sessionId});
  }

  void _removeSession(String sessionId) {
    final ids = [
      for (final entry in _entries.values)
        if (entry.sessionId == sessionId) entry.ask.id,
    ];
    ids.forEach(_remove);
    _followed.remove(sessionId)?.release();
  }

  void _follow(String sessionId, String profile) {
    if (_followed.containsKey(sessionId)) return;
    if (_followed.length >= maxFollowed) {
      _log.info('Too many sessions wait at once to follow all of them');
      return;
    }
    final lease =
        _line.leases.share(sessionId) ??
        _line.leases.hold(sessionId, profile: profile);
    _followed[sessionId] = lease;
    unawaited(
      lease.snapshot.then<void>(
        (_) {},
        onError: (Object error) {
          _log.info('Could not follow a waiting session: ${error.runtimeType}');
          if (identical(_followed[sessionId], lease)) {
            _followed.remove(sessionId);
          }
        },
      ),
    );
  }

  /// Releases the sessions that neither wait nor have a request here.
  void _letGo() {
    final needed = {
      for (final ids in _waiting.values) ...ids,
      for (final entry in _entries.values) entry.sessionId,
    };
    final done = [
      for (final id in _followed.keys)
        if (!needed.contains(id)) id,
    ];
    for (final id in done) {
      _followed.remove(id)?.release();
    }
  }

  void _publish() {
    final entries = _entries.values.toList()
      ..sort((a, b) {
        final byTime = switch ((a.ask.askedAt, b.ask.askedAt)) {
          (final first?, final second?) => first.compareTo(second),
          _ => 0,
        };
        return byTime != 0 ? byTime : a.arrival.compareTo(b.arrival);
      });
    final next = [for (final entry in entries) entry.ask];
    final current = _asks.value;
    // The cards are made anew by every event; the list only changes when a
    // request appears, goes or changes its words.
    if (current.length == next.length &&
        Iterable<int>.generate(next.length).every(
          (i) => current[i].id == next[i].id && current[i].chat == next[i].chat,
        )) {
      return;
    }
    _asks.value = List.unmodifiable(next);
  }

  Future<void> close() async {
    await _frames.cancel();
    await _requests.cancel();
    _followed.clear();
    _entries.clear();
    _asks.close();
    given.close();
  }
}

final class _Entry {
  _Entry({
    required this.ask,
    required this.sessionId,
    required this.profile,
    required this.arrival,
    this.prompt,
    this.request,
  });

  final Ask ask;
  final String sessionId;
  final String profile;
  final int arrival;
  final hermes.HermesPrompt? prompt;
  final hermes.ServerRequest? request;
}
