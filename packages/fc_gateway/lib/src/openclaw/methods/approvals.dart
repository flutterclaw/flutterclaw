import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../auth/scopes.dart';
import '../encode/prompts.dart';
import '../wire/errors.dart';
import '../wire/hub.dart';
import '../wire/prompt_ledger.dart';
import '../wire/run_relay.dart';
import 'method_table.dart';

/// Adds the methods with which operators answer the agent: approvals of tools
/// and questions.
void registerPrompts(MethodTable table, OpenClawHub hub) {
  final approvals = _Approvals(hub);
  final questions = _Questions(hub);
  table
    ..add('exec.approval.list', approvals.list, scope: Scope.approvals)
    ..add('exec.approval.get', approvals.get, scope: Scope.approvals)
    ..add('exec.approval.resolve', approvals.resolve, scope: Scope.approvals)
    ..add('approval.get', approvals.snapshot, scope: Scope.approvals)
    ..add('approval.resolve', approvals.settle, scope: Scope.approvals)
    ..add('plugin.approval.list', approvals.listPlugin, scope: Scope.approvals)
    ..add('plugin.approval.resolve', approvals.resolve, scope: Scope.approvals)
    ..add(
      'openclaw.approval.list',
      (call) => const <Object?>[],
      scope: Scope.approvals,
      isAdvertised: false,
    )
    ..add('question.list', questions.list, scope: Scope.questions)
    ..add('question.get', questions.get, scope: Scope.questions)
    ..add('question.resolve', questions.resolve, scope: Scope.questions)
    ..announceEvents(const [
      'exec.approval.requested',
      'exec.approval.resolved',
      'plugin.approval.requested',
      'plugin.approval.resolved',
      'session.approval',
      'question.requested',
      'question.resolved',
    ]);
}

final class _Approvals {
  const _Approvals(this._hub);

  final OpenClawHub _hub;

  RunRelay get _relay => _hub.relay;

  InteractionService get _interactions => _hub.context.runtime.interactions;

  ApprovalPrompt? _open(String id) => _interactions
      .open()
      .whereType<ApprovalPrompt>()
      .where((prompt) => prompt.id == id)
      .firstOrNull;

  /// An approval that is over, if it was not long ago.
  (ApprovalPrompt, JsonMap)? _settled(String id) {
    final settled = _relay.prompts.find(id);
    return switch (settled?.prompt) {
      final ApprovalPrompt prompt => (
        prompt,
        approvalSnapshot(
          prompt,
          scrub: _relay.scrub,
          settled: settled,
          say: _hub.context.runtime.say,
        ),
      ),
      _ => null,
    };
  }

  static const OpenClawError _unknown = OpenClawError.invalid(
    'unknown or expired approval id',
    details: {
      'reason': OpenClawError.approvalNotFound,
      'remediation':
          'Re-request the action; pending approvals are cleared after expiry '
          'or restart.',
    },
  );

  static const OpenClawError _notFound = OpenClawError.invalid(
    'approval not found',
    details: {'reason': OpenClawError.approvalNotFound},
  );

  List<JsonMap> list(MethodCall call) => [
    for (final prompt in _interactions.open().whereType<ApprovalPrompt>())
      approvalRow(
        prompt,
        place: _relay.placeOf(prompt),
        scrub: _relay.scrub,
        say: _hub.context.runtime.say,
      ),
  ];

  /// Every tool asks like a command does. Only a client that does not know that
  /// form gets the list here, so that no other shows an approval twice.
  List<JsonMap> listPlugin(MethodCall call) => [
    if (RunRelay.wantsPluginApprovals(call.from))
      for (final prompt in _interactions.open().whereType<ApprovalPrompt>())
        pluginApprovalRow(
          prompt,
          place: _relay.placeOf(prompt),
          scrub: _relay.scrub,
          say: _hub.context.runtime.say,
        ),
  ];

  JsonMap get(MethodCall call) => approvalDetails(
    _open(call.params.requireStr('id').trim()) ?? (throw _unknown),
    scrub: _relay.scrub,
  );

  Future<JsonMap> resolve(MethodCall call) async {
    final params = call.params..require(const ['id', 'decision']);
    final id = params.requireStr('id').trim();
    final choice = Decision.tryParse(params.requireStr('decision'));
    if (choice == null) throw const OpenClawError.invalid('invalid decision');
    final prompt = _open(id);
    if (prompt == null) {
      final settled = _relay.prompts.find(id);
      if (settled == null || settled.prompt is! ApprovalPrompt) throw _unknown;
      // Answered twice the same way, which is as good as once.
      if (Decision.of(settled.choice) == Decision.of(choice)) {
        return const {'ok': true};
      }
      throw const OpenClawError.invalid(
        'approval already resolved',
        details: {'reason': 'APPROVAL_ALREADY_RESOLVED'},
      );
    }
    await _decide(call, prompt, choice);
    return const {'ok': true};
  }

  Future<AnswerStatus> _decide(
    MethodCall call,
    ApprovalPrompt prompt,
    ApprovalChoice choice,
  ) {
    if (!Decision.allowedFor(prompt).contains(Decision.of(choice))) {
      throw OpenClawError.invalid(
        '${Decision.of(choice)} is unavailable for this command',
      );
    }
    return _interactions.approve(prompt.id, choice, by: call.principal);
  }

  JsonMap snapshot(MethodCall call) {
    final id = call.params.requireStr('id').trim();
    final prompt = _open(id);
    if (prompt != null) {
      return {
        'approval': approvalSnapshot(
          prompt,
          scrub: _relay.scrub,
          say: _hub.context.runtime.say,
        ),
        if (!call.principal.canApprove) 'canDecide': false,
      };
    }
    final (_, approval) = _settled(id) ?? (throw _notFound);
    return {'approval': approval};
  }

  Future<JsonMap> settle(MethodCall call) async {
    final params = call.params..require(const ['id', 'kind', 'decision']);
    final id = params.requireStr('id').trim();
    final choice = Decision.tryParse(params.requireStr('decision'));
    if (choice == null) throw const OpenClawError.invalid('invalid decision');
    if (params.requireStr('kind') != 'exec') throw _notFound;
    final prompt = _open(id);
    final applied =
        prompt != null &&
        await _decide(call, prompt, choice) == AnswerStatus.resolved;
    final (_, approval) = _settled(id) ?? (throw _notFound);
    return {'applied': applied, 'approval': approval};
  }
}

final class _Questions {
  const _Questions(this._hub);

  final OpenClawHub _hub;

  RunRelay get _relay => _hub.relay;

  InteractionService get _interactions => _hub.context.runtime.interactions;

  Iterable<ClarifyPrompt> get _open =>
      _interactions.open().whereType<ClarifyPrompt>();

  JsonMap list(MethodCall call) => {
    'questions': [for (final prompt in _open) _row(prompt)],
  };

  JsonMap _row(ClarifyPrompt prompt, {SettledPrompt? settled}) => questionRow(
    prompt,
    place: _relay.placeOf(prompt),
    say: _hub.context.runtime.say,
    settled: settled,
  );

  JsonMap get(MethodCall call) {
    final id = call.params.requireStr('id');
    for (final prompt in _open) {
      if (prompt.id == id) {
        return {'question': _row(prompt)};
      }
    }
    final settled = _relay.prompts.find(id);
    return switch (settled?.prompt) {
      final ClarifyPrompt prompt => {
        'question': _row(prompt, settled: settled),
      },
      _ => throw _refused(id, 'was not found', 'QUESTION_NOT_FOUND'),
    };
  }

  Future<JsonMap> resolve(MethodCall call) async {
    final params = call.params;
    final id = params.requireStr('id');
    final prompt = _open.where((prompt) => prompt.id == id).firstOrNull;
    if (prompt == null) {
      final settled = _relay.prompts.find(id);
      if (settled == null || settled.prompt is! ClarifyPrompt) {
        throw _refused(id, 'was not found', 'QUESTION_NOT_FOUND');
      }
      final status = questionOutcome(settled)['status'];
      throw _refused(id, 'is already $status', 'QUESTION_ALREADY_TERMINAL');
    }
    if (params.flag('cancel')) {
      await _answer(call, prompt, const {}, null);
      return const {'status': 'cancelled'};
    }
    params.require(const ['answers']);
    final given = params.object('answers')!..require(const ['answers']);
    final answers = given.object('answers')!;
    final byQuestion = {
      for (final question in answers.values.keys)
        question: answers.strings(question)!,
    };
    final read = readAnswers(prompt, byQuestion);
    if (read == null) {
      throw _refused(
        id,
        'needs one answer to each of its questions',
        'QUESTION_INVALID_ANSWER',
      );
    }
    final shown = <String, Object?>{'answers': byQuestion};
    await _answer(call, prompt, read, byQuestion);
    return {'status': 'answered', 'answers': shown};
  }

  Future<void> _answer(
    MethodCall call,
    ClarifyPrompt prompt,
    Map<String, String> answers,
    JsonMap? shown,
  ) async {
    _relay.prompts.answering(prompt.id, shown);
    try {
      await _interactions.answer(prompt.id, answers, by: call.principal);
    } on Object {
      _relay.prompts.forgetAnswer(prompt.id);
      rethrow;
    }
  }

  static OpenClawError _refused(String id, String problem, String reason) =>
      OpenClawError.invalid(
        "question '$id' $problem",
        details: {'reason': reason},
      );
}
