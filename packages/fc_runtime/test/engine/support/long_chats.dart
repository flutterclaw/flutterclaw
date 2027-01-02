import 'package:fc_runtime/src/store/message_store.dart';

import 'engine.dart';

const String goodSummary =
    '## Historical Task Snapshot\nPlan a trip.\n\n## Goal\nLisbon in May.';

/// What a provider would count in [request], roughly.
LlmUsage countedIn(LlmRequest request) => LlmUsage(
  input:
      (request.system.stable.length +
          request.system.context.length +
          messagesOf(request).join().length) ~/
      4,
  output: 5,
  calls: 1,
);

/// An engine whose models read [window] tokens. [summary] and [review] answer
/// what it asks before a summary, and [chat] everything else.
TestEngine engineOf({
  ScriptedReply? summary,
  ScriptedReply? review,
  ScriptedReply? chat,
  int window = 32000,
  List<FakeTool>? tools,
}) {
  final engine = TestEngine(
    tools: tools ?? [FakeTool('read')],
    llm: FakeLlm(
      fallback: (request) => switch (request.purpose) {
        LlmPurpose.compaction => summary ?? FakeLlm.say(goodSummary),
        LlmPurpose.memoryReview => review ?? FakeLlm.say('NOTHING'),
        _ => chat ?? FakeLlm.say('ok', usage: countedIn(request)),
      }(request),
    ),
  );
  engine.models.catalog = FakeCatalog(contextWindow: window);
  return engine;
}

extension LongChats on TestEngine {
  /// Adds [count] questions of about [tokens] tokens with their answers.
  void talk(String sessionId, int count, {int tokens = 1000, int from = 0}) {
    for (var i = from; i < from + count; i++) {
      store.messages
        ..append(
          sessionId,
          MessageDraft(
            role: 'user',
            at: kernel.now,
            text: 'question $i ${'q' * (tokens * 4 - 60)}',
          ),
        )
        ..append(
          sessionId,
          MessageDraft(role: 'assistant', at: kernel.now, text: 'answer $i'),
        );
    }
  }

  List<LlmRequest> asked(LlmPurpose purpose) => [
    for (final request in llm.requests)
      if (request.purpose == purpose) request,
  ];

  /// Requests for a summary so far.
  int get summaries => asked(LlmPurpose.compaction).length;

  /// How often it was said that the older messages are summarized.
  int get announcements => events
      .whereType<TurnStatusChanged>()
      .where((event) => event.kind == 'compacting')
      .length;

  Future<MutationReceipt> compact(
    String sessionId, {
    String requestId = 'c',
    String? focus,
  }) => sessions.mutate(
    SessionMutation(
      sessionId: sessionId,
      requestId: requestId,
      change: CompactSession(focus: focus),
    ),
    by: Principal.owner,
  );
}
