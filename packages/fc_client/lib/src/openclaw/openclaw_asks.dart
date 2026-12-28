import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';

import '../api/ask_bounds.dart';
import '../api/asks.dart';
import '../api/chat.dart';
import '../api/live.dart';
import '../api/timeline.dart';
import '../api/trouble.dart';
import '../asks/given_answers.dart';
import '../timeline/same_item.dart';
import 'allowed_runs.dart';
import 'openclaw_errors.dart';
import 'openclaw_session_keys.dart';

/// One request or question and what became of it.
typedef AskRecord = ({Ask ask, AskState state, String? runId});

/// The requests and questions of all chats of a gateway, from both inboxes.
final class OpenClawAsks {
  OpenClawAsks(
    this.machineId, {
    required this._clock,
    required this._deviceName,
  }) : _given = GivenAnswers(_clock) {
    _given.changes.listen(_update);
  }

  final String machineId;
  final Clock _clock;

  /// What this phone is called, for commands that would run on it.
  final String _deviceName;

  late final AllowedRuns allowedRuns = AllowedRuns(_clock);

  /// What was answered on this phone.
  final GivenAnswers _given;

  final LiveValue<List<Ask>> open = LiveValue(const []);
  final StreamController<AskRecord> _updates = StreamController.broadcast(
    sync: true,
  );

  OpenClawOperator? _gateway;
  final List<StreamSubscription<Object?>> _subscriptions = [];
  final Map<String, AskRecord> _records = {};
  final Map<String, ApprovalRequest> _approvals = {};
  final Map<String, QuestionRequest> _questions = {};

  /// How requests ended, as the gateway tells it.
  final Map<String, AskState> _ended = {};

  /// Requests that were over when nobody here listened. That they were withdrawn
  /// is only the best guess.
  final Set<String> _unseen = {};

  Stream<AskRecord> get updates => _updates.stream;

  /// What is known about the requests of the chat [sessionKey], oldest first.
  Iterable<AskRecord> of(String sessionKey) =>
      _records.values.where((r) => r.ask.chat.chatId == sessionKey);

  /// See `Machine.fateOf`.
  AskState? fateOf(Ask ask) {
    if (_unseen.contains(ask.id)) return null;
    return switch (_records[ask.id]?.state) {
      AskOpen() || AskAnswering() => null,
      final state => state,
    };
  }

  /// Whether the chat waits for the user.
  bool isWaiting(String sessionKey) =>
      open.value.any((a) => a.chat.chatId == sessionKey);

  void bind(OpenClawOperator? gateway) {
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    _gateway = gateway;
    if (gateway == null) return;
    _subscriptions.addAll([
      gateway.connection.events.listen((e) => _onEvent(e.event)),
      gateway.approvals.changes.listen((_) => _sync()),
      gateway.questions.changes.listen((_) => _sync()),
    ]);
  }

  /// The inbox only drops what is over. Events also tell how it ended.
  void _onEvent(GatewayEvent event) {
    final id = event.data.text('id');
    final ask = _records[id]?.ask;
    if (id == null || ask == null) return;
    final state = switch (event.name) {
      'exec.approval.resolved' ||
      'plugin.approval.resolved' ||
      'openclaw.approval.resolved' => _decided(event.data, ask),
      'question.resolved' => switch (event.data.str('status')) {
        'answered' => AskAnswered(by: '', at: _clock.now()),
        final status => AskOver(wasWithdrawn: status != 'expired'),
      },
      _ => null,
    };
    if (state != null) _end(id, state);
  }

  AskState _decided(JsonMap data, Ask ask) {
    final by = data.text('resolvedBy');
    // The gateway gives a decision also when nobody made one.
    final wasExpired = by == null && hasExpired(ask, _gatewayTime);
    return switch (data.str('terminalStatus')) {
      'cancelled' => const AskOver(wasWithdrawn: true),
      null when !wasExpired => AskAnswered(
        choice: switch (data.str('decision')) {
          'allow-once' => ApprovalChoice.once,
          'allow-always' => ApprovalChoice.always,
          'deny' => ApprovalChoice.deny,
          _ => null,
        },
        by: by ?? '',
        at: _clock.now(),
      ),
      _ => const AskOver(),
    };
  }

  DateTime get _gatewayTime => _gateway?.connection.gatewayTime ?? _clock.now();

  /// The first word counts: an event comes before the inbox drops a request.
  void _end(String id, AskState how) {
    _ended.putIfAbsent(id, () => how);
    _update(id);
  }

  void _update(String id) {
    final record = _records[id];
    if (record == null) return;
    final state = _given.stateOf(id, ended: _ended[id]);
    if (isSameAskState(record.state, state)) return;
    _put((ask: record.ask, state: state, runId: record.runId));
    _publish();
  }

  void _sync() {
    final gateway = _gateway;
    if (gateway == null) return;
    final seen = <String>{};
    for (final request in gateway.approvals.pending) {
      seen.add(request.id);
      if (_records.containsKey(request.id)) continue;
      _approvals[request.id] = request;
      _put((
        ask: _approval(request),
        state: const AskOpen(),
        runId: request.runId,
      ));
    }
    for (final request in gateway.questions.pending) {
      seen.add(request.id);
      if (_records.containsKey(request.id)) continue;
      _questions[request.id] = request;
      _put((
        ask: _question(request),
        state: const AskOpen(),
        runId: request.runId,
      ));
    }
    for (final MapEntry(key: id, value: record) in _records.entries.toList()) {
      if (seen.contains(id) || _ended.containsKey(id)) continue;
      // It ran out, or was settled while there was no connection.
      final isExpired = hasExpired(record.ask, _gatewayTime);
      if (!isExpired) _unseen.add(id);
      _end(id, AskOver(wasWithdrawn: !isExpired));
    }
    _publish();
  }

  static bool _isOpen(AskState state) =>
      state is AskOpen || state is AskAnswering;

  void _put(AskRecord record) {
    _records[record.ask.id] = record;
    if (!_isOpen(record.state)) {
      _approvals.remove(record.ask.id);
      _questions.remove(record.ask.id);
    }
    _updates.add(record);
  }

  void _publish() {
    final next = [
      for (final record in _records.values)
        if (_isOpen(record.state)) record.ask,
    ];
    if (!_isSame(next, open.value)) open.value = List.unmodifiable(next);
    // Old answers are of no use to anybody.
    while (_records.length > 200) {
      final oldest = _records.keys.first;
      _records.remove(oldest);
      _ended.remove(oldest);
      _unseen.remove(oldest);
    }
  }

  static bool _isSame(List<Ask> a, List<Ask> b) =>
      a.length == b.length && a.indexed.every((e) => identical(e.$2, b[e.$1]));

  ChatRef _chat(String? sessionKey, String? agentId) {
    final key = sessionKey ?? 'agent:${agentId ?? 'main'}:main';
    return ChatRef(
      machineId: machineId,
      agentId: SessionKey.parse(key, defaultAgentId: agentId).agentId,
      chatId: key,
    );
  }

  ApprovalAsk _approval(ApprovalRequest request) {
    final isExec = request.kind == ApprovalKind.exec;
    final host = request.host;
    return ApprovalAsk(
      id: request.id,
      chat: _chat(request.sessionKey, request.agentId),
      askedAt: request.createdAt,
      expiresAt: request.expiresAt,
      subject: isExec ? ApprovalSubject.command : ApprovalSubject.other,
      toolName: request.toolName,
      action: boundedText(request.command ?? request.title),
      explanation: switch (request.description) {
        final description? => boundedText(description),
        null => null,
      },
      path: boundedName(request.cwd),
      runsOn: host == null || host == 'gateway'
          ? null
          : request.nodeId == _gateway?.connection.identity.deviceId
          ? _deviceName
          : boundedName(request.nodeId ?? host),
      reason: switch (request.warning) {
        final warning? => boundedText(warning),
        null => null,
      },
      choices: [
        for (final decision in ApprovalDecision.values)
          if (request.decisions.contains(decision))
            switch (decision) {
              ApprovalDecision.allowOnce => ApprovalChoice.once,
              ApprovalDecision.allowAlways => ApprovalChoice.always,
              ApprovalDecision.deny => ApprovalChoice.deny,
            },
      ],
    );
  }

  QuestionAsk _question(QuestionRequest request) => QuestionAsk(
    id: request.id,
    chat: _chat(request.sessionKey, request.agentId),
    askedAt: request.createdAt,
    expiresAt: request.expiresAt,
    questions: [
      for (final question in request.questions)
        Question(
          id: question.id,
          text: question.text,
          choices: [
            for (final option in question.options)
              QuestionChoice(value: option.value, detail: option.description),
          ],
          allowsSeveral: question.allowsSeveral,
          allowsOther: question.allowsOther || question.options.isEmpty,
          isSecret: question.isSecret,
        ),
    ],
  );

  Future<AskOutcome> decide(ApprovalAsk ask, ApprovalChoice choice) async {
    final decision = switch (choice) {
      ApprovalChoice.once => ApprovalDecision.allowOnce,
      ApprovalChoice.always => ApprovalDecision.allowAlways,
      ApprovalChoice.deny => ApprovalDecision.deny,
      // The gateway has nothing in between once and always.
      ApprovalChoice.chat => throw const Trouble(TroubleKind.unsupported),
    };
    final gateway = _requireConnected();
    if (!_waits(ask.id)) return AskOutcome.tooLate;
    return _given.decide(ask, choice, () async {
      final request = _approvals[ask.id];
      if (request == null) return AskOutcome.tooLate;
      // The command can be here before the gateway confirms the answer.
      if (choice != ApprovalChoice.deny) allowedRuns.add(request);
      var isAccepted = false;
      try {
        final outcome = await _send(
          gateway.approvals.resolve(request, decision),
          waits: () => gateway.approvals.pending.any((r) => r.id == ask.id),
        );
        isAccepted = outcome == AskOutcome.accepted;
        return outcome;
      } finally {
        if (!isAccepted) allowedRuns.remove(ask.id);
      }
    });
  }

  Future<AskOutcome> answer(
    QuestionAsk ask,
    Map<String, List<String>>? answers,
  ) async {
    final gateway = _requireConnected();
    if (!_waits(ask.id)) return AskOutcome.tooLate;
    return _given.answer(ask, answers, () async {
      final request = _questions[ask.id];
      if (request == null) return AskOutcome.tooLate;
      return _send(
        answers == null
            ? gateway.questions.dismiss(request)
            : gateway.questions.answer(request, answers),
        waits: () => gateway.questions.pending.any((r) => r.id == ask.id),
      );
    });
  }

  /// An answer is for now: it must not arrive an hour later.
  OpenClawOperator _requireConnected() {
    final gateway = _gateway;
    if (gateway == null || gateway.connection.status is! ConnectionReady) {
      throw const Trouble(TroubleKind.unreachable);
    }
    return gateway;
  }

  bool _waits(String id) {
    final record = _records[id];
    return record != null && _isOpen(record.state);
  }

  /// The inbox drops what was answered elsewhere or is over, so that it no
  /// longer [waits].
  static Future<AskOutcome> _send(
    Future<void> request, {
    required bool Function() waits,
  }) async {
    try {
      await request;
      return AskOutcome.accepted;
    } on OpenClawException catch (error) {
      if (error is GatewayRejected && !waits()) return AskOutcome.tooLate;
      throw openClawTrouble(error);
    }
  }

  void close() {
    bind(null);
    _given.close();
    open.close();
    unawaited(_updates.close());
  }
}
