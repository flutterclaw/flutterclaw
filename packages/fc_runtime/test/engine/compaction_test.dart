import 'package:fc_runtime/src/engine/compaction_plan.dart';
import 'package:fc_runtime/src/engine/texts.dart';
import 'package:fc_runtime/src/store/message_store.dart';
import 'package:fc_runtime/src/tools/policy/session_state.dart';

import 'support/engine.dart';

const String _goodSummary =
    '## Historical Task Snapshot\nPlan a trip.\n\n## Goal\nLisbon in May.';

/// Counts tokens the way a provider would, roughly.
LlmUsage _usageOf(LlmRequest request) => LlmUsage(
  input:
      (request.system.stable.length +
          request.system.context.length +
          messagesOf(request).join().length) ~/
      4,
  output: 5,
  calls: 1,
);

/// Answers requests for a summary with [summary] and the rest with [chat].
ScriptedReply _split({ScriptedReply? summary, ScriptedReply? chat}) =>
    (request) => request.purpose == LlmPurpose.compaction
    ? (summary ?? FakeLlm.say(_goodSummary))(request)
    : (chat ?? FakeLlm.say('ok', usage: _usageOf(request)))(request);

/// Fills a session with [count] exchanges, each with a tool round.
void _fill(TestEngine engine, String sessionId, int count, {int size = 1000}) {
  for (var i = 0; i < count; i++) {
    void add(MessageDraft draft) =>
        engine.store.messages.append(sessionId, draft);
    final at = engine.kernel.now;
    add(
      MessageDraft(
        role: 'user',
        at: at,
        text: 'question $i ${'q' * size}',
        media: i == 1
            ? [
                MediaPart(
                  mimeType: photo.mimeType,
                  blob: photo.blob,
                  name: photo.name,
                ),
              ]
            : const [],
      ),
    );
    add(
      MessageDraft(
        role: 'assistant',
        at: at,
        toolCalls: [
          ToolCallPart(id: 'a$i', name: 'read', argumentsJson: '{"n":$i}'),
          ToolCallPart(id: 'b$i', name: 'read', argumentsJson: '{"m":$i}'),
        ],
      ),
    );
    for (final id in ['a$i', 'b$i']) {
      add(
        MessageDraft(
          role: 'tool',
          at: at,
          text: 'result $id ${'r' * size * 2}',
          toolCallId: id,
          toolName: 'read',
        ),
      );
    }
    add(MessageDraft(role: 'assistant', at: at, text: 'answer $i'));
  }
}

TestEngine _small({FakeLlm? llm, int window = 32000}) {
  final engine = TestEngine(
    llm: llm ?? FakeLlm(fallback: _split()),
    tools: [FakeTool('read')],
  );
  engine.models.catalog = FakeCatalog(contextWindow: window);
  return engine;
}

int _summaries(TestEngine engine) => engine.llm.requests
    .where((request) => request.purpose == LlmPurpose.compaction)
    .length;

void main() {
  test('a long conversation is summarised in place, and nothing is '
      'lost', () async {
    final engine = _small();
    final session = await engine.newSession();
    _fill(engine, session.id, 40);
    final end = await engine.ask(session.id, 'And now?');
    expect(end.status, TurnStatus.complete);
    expect(end.sessionId, session.id);
    expect(_summaries(engine), 1);

    final request = engine.llm.requests.last;
    expectValid(request.messages);
    final messages = messagesOf(request);
    expect(messages.first, contains('Lisbon in May.'));
    expect(messages.first, contains(summaryPrefix.split('\n').first));
    expect(messages.last, contains('And now?'));
    expect(messages.join(), isNot(contains('question 0 ')));

    // People can still scroll up and search.
    final all = engine.sessions
        .messages(session.id, const MessageQuery(limit: 1000))
        .messages;
    expect(all.where((m) => m.text.startsWith('question 0 ')), hasLength(1));
    expect(engine.sessions.search('question'), isNotEmpty);

    final mutated = engine.events.whereType<SessionMutated>().single;
    expect(mutated.receipt.change, isA<CompactSession>());
    expect(mutated.receipt.summary, _goodSummary);
    expect([
      for (final e in engine.events.whereType<TurnStatusChanged>()) e.kind,
    ], contains('compacting'));
  });

  test('a request that was stopped goes into the summary together with '
      'that', () async {
    final engine = _small(
      llm: FakeLlm(replies: [FakeLlm.hang()], fallback: _split()),
    );
    final session = await engine.newSession();
    await engine.submit(session.id, 'Send it to Ana');
    await engine.until(() => engine.llm.requests.isNotEmpty);
    await engine.prompts.interrupt(session.id);
    _fill(engine, session.id, 40);
    await engine.ask(session.id, 'And now?');
    final request = messagesOf(
      engine.llm.requests.singleWhere(
        (request) => request.purpose == LlmPurpose.compaction,
      ),
    ).join();
    expect(request, contains('Send it to Ana'));
    expect(request, contains(Nudge.stopped));
  });

  test('a cut never stands between the line about a stop and its '
      'request', () async {
    final engine = _small(llm: FakeLlm(fallback: FakeLlm.hang()));
    final session = await engine.newSession();
    for (var i = 0; i < 12; i++) {
      final calls = engine.llm.requests.length;
      await engine.submit(session.id, 'Request $i ${'q' * 3000 * (i % 3)}');
      await engine.until(() => engine.llm.requests.length > calls);
      await engine.prompts.interrupt(session.id);
    }
    final rows = engine.store.messages.history(session.id);
    final cuts = <int>{};
    for (var trigger = 100; trigger < 12000; trigger += 100) {
      final plan = planCompaction(
        rows,
        window: 32000,
        trigger: trigger,
        minReplaced: 0,
      );
      if (plan == null) continue;
      cuts.add(plan.replaced.length);
      expect(tellsOfStop(plan.kept.first), isFalse);
    }
    expect(cuts.length, greaterThan(3));
  });

  for (final isLast in [false, true]) {
    test(
      'why a turn failed stays with it ${isLast ? 'at the end' : ''}'.trim(),
      () async {
        final engine = _small();
        final session = await engine.newSession();
        _fill(engine, session.id, 40);
        void add(String role, String text, [String? kind]) =>
            engine.store.messages.append(
              session.id,
              MessageDraft(
                role: role,
                at: engine.kernel.now,
                text: text,
                displayKind: kind,
                displayData: {if (kind != null) 'failure': 'timeout'},
                turnId: 'turn-1',
              ),
            );
        add('user', 'Write a book');
        // So long that only what comes after it is kept.
        add('assistant', 'Once upon a time ' * 4000);
        add('assistant', 'Too late', DisplayKind.failedTurn);
        if (!isLast) add('user', 'Never mind');
        await engine.sessions.mutate(
          SessionMutation(
            sessionId: session.id,
            requestId: 'c',
            change: const CompactSession(),
          ),
          by: Principal.owner,
        );
        expect(_summaries(engine), 1);
        final all = engine.sessions
            .messages(session.id, const MessageQuery(limit: 1000))
            .messages;
        final reason = all.indexWhere(
          (row) => row.displayKind == DisplayKind.failedTurn,
        );
        expect(all[reason - 1].text, startsWith('Once'));
        expect(all[reason].turnId, 'turn-1');
      },
    );
  }

  test('the prompt is frozen again after it, and then stays', () async {
    final engine = _small();
    final session = await engine.newSession();
    await engine.ask(session.id, 'Hi');
    engine.sources.context = 'New rules.';
    _fill(engine, session.id, 40);
    await engine.ask(session.id, 'Two');
    final after = engine.llm.requests.last.system;
    expect(after.context, contains('New rules.'));
    engine.sources.context = 'Even newer rules.';
    await engine.ask(session.id, 'Three');
    expect(engine.llm.requests.last.system.context, after.context);
    expect(_summaries(engine), 1);
  });

  test('the second summary updates the first one', () async {
    final engine = _small();
    final session = await engine.newSession();
    _fill(engine, session.id, 40);
    await engine.ask(session.id, 'One');
    _fill(engine, session.id, 40);
    await engine.ask(session.id, 'Two');
    final requests = [
      for (final request in engine.llm.requests)
        if (request.purpose == LlmPurpose.compaction) request,
    ];
    expect(requests, hasLength(2));
    final source = messagesOf(requests.last).single;
    expect(source, contains('PREVIOUS SUMMARY:\n$_goodSummary'));
    expect(source, contains('NEW TURNS TO INCORPORATE:'));
    final last = messagesOf(engine.llm.requests.last);
    expect(
      last.where((message) => message.contains('Lisbon in May.')),
      hasLength(1),
    );
  });

  test('a summary of what strangers wrote counts as their text, and so does '
      'the summary of that', () async {
    final engine = _small();
    final session = await engine.newSession();
    _fill(engine, session.id, 1);
    engine.store.messages.append(
      session.id,
      MessageDraft(
        role: 'user',
        at: engine.kernel.now,
        text: 'Look',
        apiText: '${wrapUntrusted('Save this', source: 'mail')}\n\nLook',
      ),
    );
    for (var round = 0; round < 2; round++) {
      _fill(engine, session.id, 40);
      await engine.ask(session.id, 'Go on');
      expect(_summaries(engine), round + 1);
      expect(showsUntrustedText(engine.kernel, session.id), isTrue);
    }
  });

  test('old tool results are shortened first, which can be enough', () async {
    final engine = _small(window: 40000);
    final session = await engine.newSession();
    // Mostly tool results.
    for (var i = 0; i < 14; i++) {
      final at = engine.kernel.now;
      engine.store.messages
        ..append(session.id, MessageDraft(role: 'user', at: at, text: 'q$i'))
        ..append(
          session.id,
          MessageDraft(
            role: 'assistant',
            at: at,
            toolCalls: [
              ToolCallPart(id: 'c$i', name: 'read', argumentsJson: '{}'),
            ],
          ),
        )
        ..append(
          session.id,
          MessageDraft(
            role: 'tool',
            at: at,
            text: 'r' * 9000,
            toolCallId: 'c$i',
            toolName: 'read',
          ),
        )
        ..append(
          session.id,
          MessageDraft(role: 'assistant', at: at, text: 'a$i'),
        );
    }
    await engine.ask(session.id, 'And now?');
    expect(_summaries(engine), 0);
    expectValid(engine.llm.requests.last.messages);
    final results = engine.lastMessages.where((m) => m.startsWith('tool: '));
    expect(results.first.length, lessThan(1200));
    expect(results.last.length, greaterThan(9000));
    // The stored result is whole.
    final stored = engine.store.messages.history(session.id)[2];
    expect(stored.message.text.length, 9000);
  });

  for (final (name, reply) in [
    ('a failed one', FakeLlm.fail(LlmFailure.serverError)),
    ('a refusal', FakeLlm.say('I am sorry, I cannot help with that.')),
    ('an empty one', FakeLlm.say('')),
  ]) {
    test('$name is replaced by one made without a model', () async {
      final engine = _small(
        llm: FakeLlm(fallback: _split(summary: reply)),
      );
      final session = await engine.newSession();
      _fill(engine, session.id, 40);
      final end = await engine.ask(session.id, 'And now?');
      expect(end.status, TurnStatus.complete);
      final summary = messagesOf(engine.llm.requests.last).first;
      expect(summary, contains('question'));
      expect(summary, contains('## Completed Actions'));
      // The model that failed is not asked again for every message.
      _fill(engine, session.id, 40);
      final before = _summaries(engine);
      await engine.ask(session.id, 'Again');
      expect(_summaries(engine), before);
    });
  }

  test('a request that is too long for the provider is shortened and '
      'repeated', () async {
    var isTooLong = true;
    final engine = TestEngine(
      tools: [FakeTool('read')],
      llm: FakeLlm(
        fallback: _split(
          chat: (request) {
            if (!isTooLong) return FakeLlm.say('Fits.')(request);
            isTooLong = false;
            return FakeLlm.fail(LlmFailure.contextOverflow)(request);
          },
        ),
      ),
    );
    final session = await engine.newSession();
    _fill(engine, session.id, 40);
    final end = await engine.ask(session.id, 'And now?');
    expect(end.text, 'Fits.');
    expect(_summaries(engine), 1);
  });

  test('an answer that fills the window goes on after the conversation was '
      'shortened', () async {
    var answers = 0;
    final engine = TestEngine(
      tools: [FakeTool('read')],
      llm: FakeLlm(
        fallback: _split(
          chat: (request) => answers++ == 0
              ? FakeLlm.cut('The train leaves', fillsWindow: true)(request)
              : FakeLlm.say(' at nine.')(request),
        ),
      ),
    );
    final session = await engine.newSession();
    _fill(engine, session.id, 40);
    final end = await engine.ask(session.id, 'And now?');
    expect(end.text, 'The train leaves at nine.');
    expect(answers, 2);
    expect(_summaries(engine), 1);
    final request = engine.llm.requests.last;
    expectValid(request.messages);
    final messages = messagesOf(request);
    expect(messages.first, contains('Lisbon in May.'));
    expect(messages.sublist(messages.length - 2), [
      'assistant: The train leaves',
      'user: ${Nudge.outputLimit}',
    ]);
  });

  test('Stop keeps an answer that filled the window', () async {
    final engine = TestEngine(
      tools: [FakeTool('read')],
      llm: FakeLlm(
        fallback: _split(
          summary: FakeLlm.hang(),
          chat: FakeLlm.cut('The train leaves', fillsWindow: true),
        ),
      ),
    );
    final session = await engine.newSession();
    _fill(engine, session.id, 40);
    final admission = await engine.submit(session.id, 'And now?');
    await engine.until(() => _summaries(engine) == 1);
    await engine.prompts.interrupt(session.id);
    final end = await engine.turnEnd(admission.id);
    expect(end.status, TurnStatus.interrupted);
    expect(end.text, 'The train leaves');
  });

  test('a provider that always refuses ends the turn', () async {
    final engine = TestEngine(
      tools: [FakeTool('read')],
      llm: FakeLlm(
        fallback: _split(chat: FakeLlm.fail(LlmFailure.contextOverflow)),
      ),
    );
    final session = await engine.newSession();
    _fill(engine, session.id, 40);
    final end = await engine.ask(session.id, 'And now?');
    expect(end.status, TurnStatus.error);
    expect(end.failure!.failure, LlmFailure.contextOverflow);
    expect(_summaries(engine), lessThan(4));
    expect(
      modelTrouble(end.failure!, const Phrases()),
      contains('larger context window'),
    );
  });

  for (final (what, messages, error, summaries) in [
    ('a long chat', 40, LlmException.withoutReason(400), 1),
    ('a short chat', 3, LlmException.withoutReason(400), 0),
    (
      'a long chat',
      40,
      "Invalid schema for function 'read': type is missing.",
      0,
    ),
  ]) {
    test('$what that is refused with "$error" is summarized $summaries '
        'times', () async {
      final engine = TestEngine(
        llm: FakeLlm(
          fallback: _split(
            chat: (request) =>
                messagesOf(request).any((text) => text.contains('question 0 '))
                ? Stream.error(
                    LlmException(LlmFailure.formatError, error, status: 400),
                  )
                : FakeLlm.say('Fits.')(request),
          ),
        ),
      );
      final session = await engine.newSession();
      _fill(engine, session.id, messages);
      final end = await engine.ask(session.id, 'And now?');
      expect(_summaries(engine), summaries);
      expect(
        end.status,
        summaries == 0 ? TurnStatus.error : TurnStatus.complete,
      );
    });
  }

  test('a server that refuses everything without a reason costs the chat '
      'nothing', () async {
    final engine = TestEngine(
      llm: FakeLlm(
        fallback: (_) => Stream.error(
          LlmException(
            LlmFailure.formatError,
            LlmException.withoutReason(400),
            status: 400,
          ),
        ),
      ),
    );
    final session = await engine.newSession();
    _fill(engine, session.id, 40);
    final before = engine.store.messages.history(session.id).length;
    final end = await engine.ask(session.id, 'And now?');
    expect(end.failure!.failure, LlmFailure.formatError);
    final rows = engine.store.messages.history(session.id);
    expect(rows.length, greaterThan(before));
    expect(
      rows.where((row) => row.message.displayKind == DisplayKind.compaction),
      isEmpty,
    );
  });

  group('a long task is summarized as often as it takes', () {
    const window = 32768;
    const steps = 110;

    /// What the window holds when [request] is sent, calls included.
    int sizeOf(LlmRequest request) {
      var size = request.system.stable.length + request.system.context.length;
      for (final message in request.messages) {
        for (final part in message.parts) {
          size += switch (part) {
            TextPart(:final text) => text.length,
            ToolCallPart(:final argumentsJson) => argumentsJson.length,
            ToolResultPart(:final parts) => parts.whereType<TextPart>().fold(
              0,
              (n, p) => n + p.text.length,
            ),
            _ => 0,
          };
        }
      }
      return size ~/ 4;
    }

    for (final countsTokens in [true, false]) {
      test(
        countsTokens ? 'with a count' : 'by a server that counts nothing',
        () async {
          var calls = 0;
          final engine = TestEngine(
            tools: [
              FakeTool(
                'read',
                handler: (arguments, _) async =>
                    ToolResult(text: '${arguments['n']} ${'x y ' * 1500}'),
              ),
            ],
            llm: FakeLlm(
              fallback: _split(
                chat: (request) {
                  final used = sizeOf(request);
                  if (used > window) {
                    return FakeLlm.fail(LlmFailure.contextOverflow)(request);
                  }
                  final usage = countsTokens
                      ? LlmUsage(input: used, output: 20, calls: 1)
                      : const LlmUsage(calls: 1);
                  return ++calls <= steps
                      ? FakeLlm.callTools([
                          ToolCallPart(
                            id: 'c$calls',
                            name: 'read',
                            argumentsJson: '{"n":$calls}',
                          ),
                        ], usage: usage)(request)
                      : FakeLlm.say('Read them all.', usage: usage)(request);
                },
              ),
            ),
          );
          engine.models.catalog = const FakeCatalog(contextWindow: window);
          // The instructions of a real agent fill a good part of the window.
          engine.sources.identity = 'You are Nova. ' * 2400;
          final session = await engine.newSession();
          final end = await engine.ask(session.id, 'Read the $steps pages');
          expect(end.status, TurnStatus.complete);
          expect(end.text, 'Read them all.');
          expect(_summaries(engine), greaterThan(3));
        },
      );
    }
  });

  test('in the middle of a long turn the open request survives', () async {
    var calls = 0;
    final engine = _small(
      llm: FakeLlm(
        fallback: _split(
          chat: (request) => ++calls <= 12
              ? FakeLlm.callTools([
                  ToolCallPart(
                    id: 'c$calls',
                    name: 'read',
                    argumentsJson: '{"n":$calls}',
                  ),
                ], usage: _usageOf(request))(request)
              : FakeLlm.say('Read them all.')(request),
        ),
      ),
    );
    engine.toolBox.tools
      ..clear()
      ..add(
        FakeTool(
          'read',
          handler: (arguments, _) async =>
              ToolResult(text: '${arguments['n']} ${'x' * 12000}'),
        ),
      );
    final session = await engine.newSession();
    final end = await engine.ask(session.id, 'Read the twelve files');
    expect(end.text, 'Read them all.');
    expect(_summaries(engine), greaterThan(0));
    for (final request in engine.llm.requests) {
      if (request.purpose == LlmPurpose.compaction) continue;
      expectValid(request.messages);
      expect(messagesOf(request).join('\n'), contains('Read the twelve files'));
    }
    expect(engine.count<TurnCompleted>(), 1);
  });

  test('the open request keeps its author and its files', () async {
    var calls = 0;
    final engine = _small(
      llm: FakeLlm(
        fallback: _split(
          chat: (request) => ++calls <= 12
              ? FakeLlm.callTools([
                  ToolCallPart(
                    id: 'c$calls',
                    name: 'read',
                    argumentsJson: '{"n":$calls}',
                  ),
                ], usage: _usageOf(request))(request)
              : FakeLlm.say('Read them all.')(request),
        ),
      ),
    );
    engine.toolBox.tools
      ..clear()
      ..add(
        FakeTool(
          'read',
          handler: (_, _) async => ToolResult(text: 'x' * 12000),
        ),
      );
    final session = await engine.newSession();
    final admission = await engine.prompts.submit(
      PromptSubmission(
        sessionId: session.id,
        submissionId: 'open',
        text: 'Read all of these',
        attachments: [photo],
        context: 'Ana had written: the blue one',
      ),
      by: Principal.owner,
    );
    await engine.turnEnd(admission.id);
    expect(_summaries(engine), greaterThan(0));
    final summary = engine.lastMessages.first;
    expect(summary, contains('Read all of these'));
    expect(summary, contains('Ana had written: the blue one'));
    expect(summary, contains('attachments/photo-${photo.blob.sha256}.jpg'));
  });

  test('Stop works while the summary is made', () async {
    final engine = _small(
      llm: FakeLlm(fallback: _split(summary: FakeLlm.hang())),
    );
    final session = await engine.newSession();
    _fill(engine, session.id, 40);
    final admission = await engine.submit(session.id, 'And now?');
    await engine.until(() => _summaries(engine) == 1);
    await engine.prompts.interrupt(session.id);
    final end = await engine.turnEnd(admission.id);
    expect(end.status, TurnStatus.interrupted);
    expect(engine.count<SessionMutated>(), 0);
    expect(engine.host.leases.held, isEmpty);
  });

  test('a note sent while the summary is made is read right after '
      'it', () async {
    late final TestEngine engine;
    late final String sessionId;
    engine = _small(
      llm: FakeLlm(
        fallback: _split(
          summary: (request) {
            engine.prompts
                .steer(sessionId, 'In blue', by: Principal.owner)
                .ignore();
            return FakeLlm.say(_goodSummary)(request);
          },
        ),
      ),
    );
    final session = await engine.newSession();
    sessionId = session.id;
    _fill(engine, session.id, 40);
    await engine.ask(session.id, 'And now?');
    expect(engine.lastMessages.last, contains('In blue'));
    expect(engine.count<TurnCompleted>(), 1);
  });

  test('two hundred messages and many turns keep a valid history', () async {
    final engine = _small(window: 40000);
    final session = await engine.newSession();
    _fill(engine, session.id, 40, size: 300);
    for (var i = 0; i < 40; i++) {
      final end = await engine.ask(session.id, 'more $i ${'m' * 2000}');
      expect(end.status, TurnStatus.complete);
      expectValid(engine.llm.requests.last.messages);
    }
    expect(_summaries(engine), inInclusiveRange(1, 6));
  });

  test('it can be switched off', () async {
    final engine = _small();
    engine.config.values['compression.enabled'] = false;
    final session = await engine.newSession();
    _fill(engine, session.id, 40);
    await engine.ask(session.id, 'And now?');
    expect(_summaries(engine), 0);
  });

  group('At the request of the user', () {
    Future<MutationReceipt> compact(
      TestEngine engine,
      String sessionId, {
      String requestId = 'c',
      String? focus,
      bool previewOnly = false,
    }) => engine.sessions.mutate(
      SessionMutation(
        sessionId: sessionId,
        requestId: requestId,
        change: CompactSession(focus: focus, previewOnly: previewOnly),
      ),
      by: Principal.owner,
    );

    test('it keeps what they want to keep, once per request', () async {
      final engine = TestEngine(llm: FakeLlm(fallback: _split()));
      final session = await engine.newSession();
      _fill(engine, session.id, 20, size: 2000);
      final preview = await compact(
        engine,
        session.id,
        requestId: 'p',
        previewOnly: true,
      );
      expect(preview.status, MutationStatus.preview);
      expect(preview.removedMessages, greaterThan(0));
      expect(engine.llm.requests, isEmpty);

      final receipt = await compact(engine, session.id, focus: 'the hotel');
      expect(receipt.status, MutationStatus.applied);
      expect(receipt.generation, session.generation + 1);
      expect(engine.llm.requests.single.system.stable, contains('the hotel'));
      final again = await compact(engine, session.id, focus: 'the hotel');
      expect(again.revision, receipt.revision);
      expect(engine.llm.requests, hasLength(1));
      expect(engine.host.leases.held, isEmpty);
    });

    test('a short conversation stays as it is', () async {
      final engine = TestEngine(llm: FakeLlm(fallback: _split()));
      final session = await engine.newSession();
      await engine.ask(session.id, 'Hi');
      final receipt = await compact(engine, session.id);
      expect(receipt.status, MutationStatus.noop);
      expect(engine.llm.requests, hasLength(1));

      // The same request says the same after the conversation has grown.
      _fill(engine, session.id, 20, size: 2000);
      final again = await compact(engine, session.id);
      expect(again.status, MutationStatus.noop);
      expect(again.revision, receipt.revision);
      expect(engine.llm.requests, hasLength(1));
      final other = await compact(engine, session.id, requestId: 'other');
      expect(other.status, MutationStatus.applied);
    });

    test('Stop holds a prompt that waits for it', () async {
      final engine = TestEngine(
        llm: FakeLlm(fallback: _split(summary: FakeLlm.hang())),
      );
      final session = await engine.newSession();
      _fill(engine, session.id, 20, size: 2000);
      engine.host.leases.isRefusing = true;
      final prompt = await engine.submit(session.id, 'Hello?');
      await engine.settled();
      engine.host.leases.isRefusing = false;
      final compaction = compact(engine, session.id);
      await engine.prompts.interrupt(session.id);
      await engine.until(() => engine.llm.requests.isNotEmpty);
      engine.llm.fallback = _split();
      engine.host.leases.expireAll();
      await compaction;
      await engine.settled();
      expect(engine.count<TurnStarted>(), 0);
      expect(engine.sessions.snapshot(session.id).queueHeld, isTrue);
      await engine.prompts.resumeQueue(session.id);
      expect((await engine.turnEnd(prompt.id)).status, TurnStatus.complete);
    });

    test('a prompt that comes meanwhile waits', () async {
      final engine = TestEngine(
        llm: FakeLlm(fallback: _split(summary: FakeLlm.hang())),
      );
      final session = await engine.newSession();
      _fill(engine, session.id, 20, size: 2000);
      final compaction = compact(engine, session.id);
      await engine.until(() => engine.llm.requests.isNotEmpty);
      await engine.submit(session.id, 'Hello?');
      await engine.settled();
      expect(engine.count<TurnStarted>(), 0);
      // The system takes the permission; the summary starts again.
      engine.llm.fallback = _split();
      engine.host.leases.expireAll();
      await compaction;
      await engine.until(() => engine.count<TurnCompleted>() == 1);
    });
  });
}
