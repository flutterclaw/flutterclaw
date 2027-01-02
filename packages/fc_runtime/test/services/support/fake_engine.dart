import 'dart:async';

import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/kernel/kernel.dart';
import 'package:fc_runtime/src/kernel/ports.dart';
import 'package:fc_runtime/src/store/message_store.dart';
import 'package:test/fake.dart';

/// Sessions on the real store, without anything that needs a turn.
final class FakeSessions implements SessionService {
  FakeSessions(this.kernel);

  final Kernel kernel;
  final List<SessionChange> changes = [];

  /// Refuses the next change with this.
  RuntimeRefusal? refusal;
  int _ids = 0;

  /// Why no model can write a summary.
  LlmException? noSummary;

  String _id() => 's${kernel.identity.authorityEpoch}-${++_ids}';

  @override
  Future<SessionRecord> create(
    NewSession session, {
    required Principal by,
  }) async {
    if (kernel.phase == RuntimePhase.draining) {
      throw const RuntimeRefusal(RefusalReason.runtimeDraining);
    }
    return kernel.store.sessions
        .create(
          session,
          id: _id(),
          agentId: session.agentId ?? kernel.agents.defaultAgent.id,
          workspace: '${kernel.home}/work',
          principalId: by.id,
          now: kernel.now,
        )
        .session;
  }

  @override
  SessionRecord? find(String id) => kernel.store.sessions.find(id);

  @override
  SessionRecord? findByKey(String key) => kernel.store.sessions.findByKey(key);

  @override
  List<String> earlierIds(String id) => kernel.store.sessions.earlierIds(id);

  @override
  String resolve(String id) => kernel.store.sessions.resolve(id);

  @override
  SessionSnapshot snapshot(String id, {int messageLimit = 100}) {
    final prompts = kernel.prompts as FakePrompts;
    final session = find(id)!;
    return SessionSnapshot(
      session: session,
      messages: null,
      pending: [
        for (final admission in prompts.all)
          if (admission.sessionId == id &&
              admission.status != AdmissionStatus.terminal)
            admission,
      ],
      prompts: const [],
      eventCursor: kernel.events.cursor,
    );
  }

  @override
  SessionPage list(SessionQuery query) => kernel.store.search.sessions(query);

  @override
  List<SessionRecord> get active => [
    for (final session in list(const SessionQuery()).sessions)
      if (session.isRunning) session,
  ];

  @override
  MessagePage messages(String id, MessageQuery query) =>
      kernel.store.messages.page(id, query);

  @override
  MessageRecord? message(String sessionId, int messageId) =>
      kernel.store.messages.find(sessionId, messageId);

  @override
  Future<MutationReceipt> mutate(
    SessionMutation mutation, {
    required Principal by,
  }) async {
    if (refusal case final refusal?) throw refusal;
    final store = kernel.store.sessions;
    final id = mutation.sessionId;
    final change = mutation.change;
    changes.add(change);
    String? target;
    int? removed;
    switch (change) {
      case ChangeListing(:final title?):
        store.update(id, {'title': title});
      case ResetSession():
        target = store.reset(id, newId: _id(), now: kernel.now).id;
      case BranchSession(:final title):
        target = store.fork(id, newId: _id(), now: kernel.now, title: title).id;
      case RewindSession(:final messageId):
        removed = kernel.store.messages.rewind(id, messageId);
      case CompactSession():
        removed = 7;
      case DeleteSession():
        store.delete(id);
      case _:
        break;
    }
    final session = find(id);
    final receipt = MutationReceipt(
      sessionId: id,
      revision: session?.revision ?? 0,
      generation: session?.generation ?? 0,
      change: change,
      targetSessionId: target,
      removedMessages: removed,
      failure: change is CompactSession ? noSummary : null,
    );
    kernel.events.emit(
      (cursor) => SessionMutated(
        cursor: cursor,
        at: kernel.now,
        agentId: 'default',
        sessionId: id,
        receipt: receipt,
        session: session,
      ),
    );
    return receipt;
  }

  @override
  Future<List<int>> append(String id, List<MessageRecord> messages) async => [
    for (final message in messages)
      kernel.store.messages.append(
        id,
        MessageDraft(role: message.role, text: message.text, at: message.at),
      ),
  ];

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Prompts on the real store. A test ends the turns itself.
final class FakePrompts implements PromptService {
  FakePrompts(this.kernel);

  final Kernel kernel;
  final List<PromptSubmission> submitted = [];
  final List<Principal> authors = [];
  final List<String> _ids = [];
  final List<String> interrupted = [];
  final List<String> resumed = [];
  final List<String> steered = [];

  /// Whether a hint reaches a running turn.
  bool acceptsSteering = false;

  /// What `submit` throws, once.
  Exception? failure;

  /// Runs right after the prompt was stored, before `submit` returns.
  void Function(PromptSubmission prompt)? onSubmit;

  Iterable<Admission> get all => [
    for (final id in _ids) ?kernel.store.admissions.find(id),
  ];

  @override
  Future<Admission> submit(
    PromptSubmission prompt, {
    required Principal by,
  }) async {
    if (failure case final failure?) {
      this.failure = null;
      throw failure;
    }
    final admission = kernel.store.admissions.admit(
      prompt,
      id: 'a${kernel.identity.authorityEpoch}-${_ids.length + 1}',
      agentId: find(prompt.sessionId)?.agentId ?? 'default',
      by: by,
      epoch: kernel.identity.authorityEpoch,
      now: kernel.now,
    );
    submitted.add(prompt);
    authors.add(by);
    _ids.add(admission.id);
    onSubmit?.call(prompt);
    return kernel.store.admissions.find(admission.id)!;
  }

  /// Runs the prompt [submissionId] to its end.
  void finish(
    String submissionId, {
    String text = 'Done',
    TurnStatus status = TurnStatus.complete,
    LlmFailure? failure,
    Duration? retryAfter,
    bool isSilent = false,
    LlmUsage usage = LlmUsage.zero,
  }) {
    final prompt = submitted.lastWhere(
      (prompt) => prompt.submissionId == submissionId,
    );
    final sessionId = prompt.sessionId;
    kernel.store.admissions.claimNext(
      sessionId,
      epoch: kernel.identity.authorityEpoch,
      turnId: 'turn-$submissionId',
      now: kernel.now,
    );
    final admission = findSubmission(
      sessionId: sessionId,
      submissionId: submissionId,
      by: Principal.system,
    )!;
    kernel.store.messages.append(
      sessionId,
      MessageDraft(role: 'assistant', text: text, at: kernel.now),
    );
    kernel.store.admissions.settle(admission.id, switch (status) {
      TurnStatus.complete => AdmissionOutcome.completed,
      TurnStatus.interrupted => AdmissionOutcome.interrupted,
      TurnStatus.error => AdmissionOutcome.failed,
    }, now: kernel.now);
    kernel.events.emit(
      (cursor) => TurnCompleted(
        cursor: cursor,
        at: kernel.now,
        agentId: admission.agentId,
        sessionId: sessionId,
        turnId: 'turn-$submissionId',
        admissionId: admission.id,
        generation: 1,
        submissionId: submissionId,
        status: status,
        text: text,
        usage: usage,
        messageIds: const [],
        duration: Duration.zero,
        failure: failure == null
            ? null
            : LlmException(
                failure,
                'The provider said ${failure.name}',
                retryAfter: retryAfter,
              ),
        isSilent: isSilent,
      ),
    );
  }

  @override
  Admission? find(String admissionId) =>
      kernel.store.admissions.find(admissionId);

  @override
  Admission? findSubmission({
    required String sessionId,
    required String submissionId,
    required Principal by,
  }) => kernel.store.admissions.findSubmission(
    sessionId: sessionId,
    submissionId: submissionId,
    principalId: by.id,
  );

  @override
  Future<Admission> cancel(String admissionId) async => kernel.store.admissions
      .settle(admissionId, AdmissionOutcome.cancelled, now: kernel.now);

  @override
  Future<void> interrupt(
    String sessionId, {
    int? generation,
    bool holdQueue = true,
    StopReason reason = StopReason.user,
  }) async => interrupted.add(sessionId);

  @override
  Future<Admission> sendNext(String admissionId) =>
      throw UnsupportedError('No test of the services needs it');

  @override
  Future<void> resumeQueue(String sessionId) async => resumed.add(sessionId);

  @override
  Future<SteerReceipt> steer(
    String sessionId,
    String text, {
    required Principal by,
    int? generation,
  }) async {
    if (acceptsSteering) steered.add(text);
    return SteerReceipt(accepted: acceptsSteering, text: text);
  }

  @override
  Future<bool> stopHelpers(String sessionId) async => false;

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Open approvals and the answers they got.
final class FakeInteractions implements InteractionService {
  final List<OpenPrompt> prompts = [];
  final Map<String, ApprovalChoice> answers = {};

  @override
  List<OpenPrompt> open({String? sessionId}) => [
    for (final prompt in prompts)
      if (sessionId == null || prompt.sessionId == sessionId) prompt,
  ];

  @override
  Future<AnswerStatus> approve(
    String promptId,
    ApprovalChoice choice, {
    required Principal by,
  }) async {
    answers[promptId] = choice;
    prompts.removeWhere((prompt) => prompt.id == promptId);
    return AnswerStatus.resolved;
  }

  @override
  bool mayAdminister(Principal by) => by.canAdminister;

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Tools by name, all of them usable.
final class FakeToolService implements ToolService {
  final List<ToolDescriptor> descriptors = [
    for (final (name, toolset) in const [
      ('read_file', 'files'),
      ('write_file', 'files'),
      ('web_search', 'web'),
      ('calendar_list', 'device'),
    ])
      ToolDescriptor(
        name: name,
        description: name,
        parameters: const {'type': 'object', 'properties': <String, Object?>{}},
        toolset: toolset,
      ),
  ];

  @override
  List<Toolset> toolsets = const [
    Toolset('files', 'Files of the workspace'),
    Toolset('web', 'The web'),
    Toolset('device', 'This phone'),
  ];

  @override
  List<ToolView> toolsOf(String agentId, {Principal by = Principal.owner}) => [
    for (final descriptor in descriptors)
      ToolView(descriptor: descriptor, isEnabled: true, isAvailable: true),
  ];

  @override
  List<ApprovalRule> rules({String? agentId}) => const [];

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class FakeSubagents implements SubagentRunner {
  @override
  void holdTime(String sessionId, {required bool isHeld}) {}

  @override
  List<SubagentHandle> of(String sessionId) => const [];

  @override
  bool isAwaited(String sessionId) => false;

  @override
  Future<void> stopAll(
    String sessionId, {
    StopReason reason = StopReason.user,
  }) async {}

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class FakeMcp extends Fake implements McpService {
  @override
  List<McpServer> get servers => const [];
}
