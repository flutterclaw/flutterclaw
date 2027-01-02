import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../encode/open_prompt_rows.dart';
import 'asked_clarify.dart';
import 'client_sessions.dart';
import 'refusals.dart';
import 'session_feed.dart';
import 'viewer.dart';
import 'wire_frame.dart';

/// How the client that sent a prompt wants to be asked during its turn.
enum AskingMode {
  /// All questions in one request.
  together,

  /// Not at all: a script waits for the answer, and nobody sits in front of it.
  never,
}

/// What the agent reads instead of an answer when nobody can give one.
const String _nobodyThere =
    'No user is available to answer in this run. Pick the best choice with '
    'your own judgment, or make the most reasonable assumption, and go on.';

/// Asks the clients what the agent wants to know, and takes their answers.
///
/// Approvals are events and are answered with a call. The questions of the
/// agent take one of two ways:
///
/// - together, as a request of the server, when the prompt was sent by a client
///   that understands this and everybody who watches does too;
/// - otherwise as events, one question after the other.
///
/// Nothing depends on a connection: a question stays open until somebody
/// answers it or the runtime takes it back, and each client that joins the
/// session gets it again.
final class QuestionDesk {
  QuestionDesk(this._runtime, this._clock, this._feedsOf, this._stampOf);

  /// Codes of an error with which a client says that it cannot show a request.
  /// It leaves the answer to the others.
  static const Set<int> _declines = {RpcError.methodNotFoundCode, 4404};

  final ClawRuntime _runtime;
  final Clock _clock;
  final Iterable<SessionFeed> Function(String sessionId) _feedsOf;

  /// Says which turn the events of a feed belong to right now.
  final JsonMap Function(SessionFeed feed) _stampOf;

  /// By the id of the runtime's prompt.
  final Map<String, AskedClarify> _open = {};

  /// Prompts whose client said how it wants to be asked, by admission id.
  final LinkedHashMap<String, ({AskingMode mode, Principal by})> _modes =
      LinkedHashMap();

  /// The client that sent this prompt wants its questions in this way.
  void askAs(String admissionId, AskingMode mode, {required Principal by}) {
    _modes[admissionId] = (mode: mode, by: by);
    if (_modes.length > 256) _modes.remove(_modes.keys.first);
  }

  /// The runtime asks something.
  void opened(OpenPrompt prompt) {
    final feeds = _feedsOf(prompt.sessionId).toList();
    if (feeds.isEmpty) return;
    switch (prompt) {
      case ApprovalPrompt():
        for (final feed in feeds) {
          feed.publish(
            'approval.request',
            approvalRow(prompt, _runtime.say),
            stamp: _stampOf(feed),
          );
        }
      case ClarifyPrompt():
        final wish = _modes[_stampOf(feeds.first)['admission_id']];
        if (wish != null && wish.mode == AskingMode.never) {
          return _decideAlone(prompt, by: wish.by);
        }
        final viewers = _viewers(feeds);
        final clarify = _open[prompt.id] = AskedClarify(
          prompt,
          isRequest:
              wish?.mode == AskingMode.together &&
              viewers.every((viewer) => viewer.takesRequests),
        );
        if (clarify.isRequest) {
          for (final feed in feeds) {
            final frame = WireFrame.json(
              clarify.request(sessionId: feed.sessionId),
            );
            for (final listener in feed.listeners.toList()) {
              listener.deliver(frame);
            }
          }
        } else {
          _publishQuestion(clarify);
        }
    }
  }

  void _decideAlone(ClarifyPrompt prompt, {required Principal by}) => unawaited(
    _runtime.interactions.answer(prompt.id, {
      for (final question in prompt.questions) question.id: _nobodyThere,
    }, by: by),
  );

  static Iterable<Viewer> _viewers(Iterable<SessionFeed> feeds) => {
    for (final feed in feeds)
      for (final listener in feed.listeners)
        if (listener is Subscription) listener.viewer,
  };

  void _publishQuestion(AskedClarify clarify) {
    final row = clarify.show();
    for (final feed in _feedsOf(clarify.prompt.sessionId)) {
      feed.publish('clarify.request', row, stamp: _stampOf(feed));
    }
  }

  void _publishSettled(
    AskedClarify clarify,
    ClarifyQuestion question, {
    required String reason,
    required String? by,
  }) {
    final row = settledRow(
      clarify.idOf(question),
      clarify.prompt.generation,
      reason: reason,
      by: by,
    );
    for (final feed in _feedsOf(clarify.prompt.sessionId)) {
      feed.publish('clarify.settled', row, stamp: _stampOf(feed));
    }
  }

  /// The runtime has its answer, or gave up.
  void settled(PromptSettled event) {
    final prompt = event.prompt;
    final reason = settledReason(event.by);
    if (prompt is ApprovalPrompt) {
      final row = settledRow(
        prompt.id,
        prompt.generation,
        reason: reason,
        choice: reason == 'resolved' ? event.choice : null,
        by: event.answeredBy,
      );
      for (final feed in _feedsOf(prompt.sessionId)) {
        feed.publish('approval.settled', row, stamp: _stampOf(feed));
      }
      return;
    }
    final clarify = _open.remove(prompt.id);
    if (clarify == null) return;
    if (clarify.shown case final question?) {
      _publishSettled(clarify, question, reason: reason, by: event.answeredBy);
    }
    if (!clarify.isRequest) return;
    for (final feed in _feedsOf(prompt.sessionId)) {
      feed.publish('request.cancel', {
        'id': clarify.requestId,
        'method': 'clarify',
        'reason': reason,
      }, stamp: _stampOf(feed));
    }
  }

  /// The open questions of a session that [viewer] answers with a call, as
  /// rows.
  List<JsonMap> rowsFor(Viewer viewer, String sessionId) {
    final now = _clock.now();
    final rows = <JsonMap>[];
    for (final prompt in _runtime.interactions.open(sessionId: sessionId)) {
      switch (prompt) {
        case ApprovalPrompt():
          rows.add(approvalRow(prompt, _runtime.say, now: now));
        case ClarifyPrompt():
          final clarify = _openedAs(prompt, viewer);
          if (clarify.isRequest && viewer.takesRequests) continue;
          rows.add(clarify.show(now: now));
      }
    }
    return rows;
  }

  /// The open questions of a session that [viewer] answers with a response.
  List<JsonMap> requestsFor(Viewer viewer, String sessionId) {
    if (!viewer.takesRequests) return const [];
    return [
      for (final prompt
          in _runtime.interactions
              .open(sessionId: sessionId)
              .whereType<ClarifyPrompt>())
        if (_openedAs(prompt, viewer) case final clarify when clarify.isRequest)
          clarify.openRequest(sessionId),
    ];
  }

  /// A question that came up while nobody watched is asked in the way that
  /// suits the first one who does.
  AskedClarify _openedAs(ClarifyPrompt prompt, Viewer viewer) =>
      _open.putIfAbsent(
        prompt.id,
        () => AskedClarify(prompt, isRequest: viewer.takesRequests),
      )..prompt = prompt;

  /// `approval.respond`.
  Future<JsonMap> approve(
    SessionRecord session, {
    required int generation,
    required String promptId,
    required String choice,
    required Principal by,
  }) async {
    final open = _runtime.interactions
        .open(sessionId: session.id)
        .where((prompt) => prompt.id == promptId)
        .firstOrNull;
    if (open == null) return _gone(session, generation, promptId);
    if (open.generation != generation) throw staleTurn(session);
    if (open is! ApprovalPrompt) throw invalidParams(field: 'prompt_id');
    final wanted = ApprovalChoice.tryParse(choice);
    if (wanted == null || !open.choices.contains(wanted)) {
      throw invalidParams(field: 'choice');
    }
    final status = await _runtime.interactions.approve(
      promptId,
      wanted,
      by: by,
    );
    return _answered(status, promptId);
  }

  /// `clarify.respond`. An empty answer skips the question.
  Future<JsonMap> clarify(
    SessionRecord session, {
    required int generation,
    required String promptId,
    required String answer,
    required Principal by,
  }) async {
    for (final clarify in _open.values) {
      if (clarify.prompt.sessionId != session.id) continue;
      final question = clarify.questionOf(promptId);
      if (question == null) continue;
      if (clarify.prompt.generation != generation) {
        throw staleTurn(session);
      }
      if (clarify.answers.containsKey(question.id)) {
        return _answered(AnswerStatus.alreadyResolved, promptId);
      }
      final status = await _take(clarify, question, answer, by: by);
      return _answered(status, promptId);
    }
    final isApproval = _runtime.interactions
        .open(sessionId: session.id)
        .any((prompt) => prompt.id == promptId);
    if (isApproval) throw invalidParams(field: 'prompt_id');
    return _gone(session, generation, promptId);
  }

  /// `clarify.lock`: one answer of a request that asks several questions. It can
  /// be given anew until all are answered: people go back to an earlier question.
  /// [mayAnswer] says whether the client watches a session.
  Future<JsonMap> lock({
    required String requestId,
    required String questionId,
    required String answer,
    required Principal by,
    required bool Function(String sessionId) mayAnswer,
  }) async {
    final clarify = _request(requestId, mayAnswer);
    if (clarify == null) return _expired;
    final question = clarify.prompt.questions
        .where((question) => question.id == questionId)
        .firstOrNull;
    if (question == null) throw invalidParams(field: 'question_id');
    final status = await _take(clarify, question, answer, by: by);
    if (status == AnswerStatus.alreadyResolved) return _expired;
    return {
      'status': 'ok',
      'remaining': [for (final question in clarify.unanswered) question.id],
    };
  }

  /// `clarify.activity`: somebody is filling in the card of a question, so its
  /// time begins anew. [requestId] is that of the request, or the prompt id of a
  /// question that was asked as an event.
  Future<JsonMap> renew(
    String sessionId,
    String requestId, {
    required Principal by,
  }) async {
    final clarify = _open.values
        .where((clarify) => clarify.prompt.sessionId == sessionId)
        .where(
          (clarify) =>
              clarify.isRequest && clarify.requestId == requestId ||
              clarify.questionOf(requestId) != null,
        )
        .firstOrNull;
    if (clarify == null) return _expired;
    final status = await _runtime.interactions.keepAnswers(
      clarify.prompt.id,
      const {},
      by: by,
    );
    return status == AnswerStatus.resolved ? const {'status': 'ok'} : _expired;
  }

  static const JsonMap _expired = {'status': 'expired'};

  /// A response of a client to a request of the server. Returns false when
  /// nothing waits for it.
  Future<bool> response(
    JsonMap frame, {
    required Viewer from,
    required bool Function(String sessionId) mayAnswer,
  }) async {
    final clarify = _request('${frame['id']}', mayAnswer);
    if (clarify == null) return false;
    final error = frame.object('error');
    if (error != null && _declines.contains(error.integer('code'))) {
      clarify.declined.add(from);
      final others = _viewers(_feedsOf(clarify.prompt.sessionId))
          .where((viewer) => viewer.takesRequests)
          .where((viewer) => !clarify.declined.contains(viewer));
      // Nobody is left who could show it.
      if (others.isEmpty) await _finish(clarify, by: from.principal);
      return true;
    }
    final given = frame.object('result')?.object('answers');
    if (given == null) {
      // "Skip" on the whole card. What was answered before counts.
      await _finish(clarify, by: from.principal);
      return true;
    }
    for (final question in clarify.prompt.questions) {
      if (!given.containsKey(question.id)) continue;
      clarify.answers[question.id] = asText(given[question.id]);
    }
    await _finish(clarify, by: from.principal);
    return true;
  }

  AskedClarify? _request(
    String requestId,
    bool Function(String sessionId) mayAnswer,
  ) {
    for (final clarify in _open.values) {
      if (clarify.requestId != requestId || !clarify.isRequest) continue;
      final watches = _feedsOf(clarify.prompt.sessionId)
          .any((feed) => mayAnswer(feed.sessionId));
      return watches ? clarify : null;
    }
    return null;
  }

  /// The words of an [answer]; several choices become a JSON list, which is
  /// what the agent reads.
  static String asText(Object? answer) => switch (answer) {
    null => '',
    final String text => text,
    _ => jsonEncode(answer),
  };

  Future<AnswerStatus> _take(
    AskedClarify clarify,
    ClarifyQuestion question,
    String answer, {
    required Principal by,
  }) async {
    clarify.answers[question.id] = answer;
    final ClarifyPrompt(:id, :sessionId) = clarify.prompt;
    final status = await _runtime.interactions.keepAnswers(id, {
      question.id: answer,
    }, by: by);
    final open = _runtime.interactions
        .open(sessionId: sessionId)
        .where((prompt) => prompt.id == id)
        .firstOrNull;
    // Otherwise every question has its answer, also from elsewhere.
    if (open is ClarifyPrompt && clarify.current != null) {
      clarify.prompt = open;
      if (clarify.shown == question) {
        _publishSettled(clarify, question, reason: 'resolved', by: by.label);
        _publishQuestion(clarify);
      }
    }
    return status;
  }

  Future<AnswerStatus> _finish(AskedClarify clarify, {required Principal by}) =>
      _runtime.interactions.answer(clarify.prompt.id, clarify.answers, by: by);

  static JsonMap _answered(AnswerStatus status, String promptId) => {
    'status': switch (status) {
      AnswerStatus.resolved => 'resolved',
      AnswerStatus.alreadyResolved => 'already_resolved',
    },
    'prompt_id': promptId,
  };

  /// A late answer: to the turn that runs it is harmless, to another one it is
  /// a mistake.
  static JsonMap _gone(SessionRecord session, int generation, String promptId) {
    if (session.generation != generation) throw staleTurn(session);
    return _answered(AnswerStatus.alreadyResolved, promptId);
  }

  void close() {
    _open.clear();
    _modes.clear();
  }
}
