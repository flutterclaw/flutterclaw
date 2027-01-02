import 'package:fc_runtime/src/engine/texts.dart';

import 'support/engine.dart';

/// Answers that ask for a tool with arguments nobody can read.
ScriptedReply _badCall({String name = 'read'}) => FakeLlm.callTools([
  ToolCallPart(id: 'bad', name: name, argumentsJson: '{"path": '),
]);

ScriptedReply _thinkOnly() => FakeLlm.say('', reasoning: 'Hmm.');

void main() {
  test('a prompt is answered, and the events come in order', () async {
    final engine = TestEngine(llm: FakeLlm(replies: [FakeLlm.say('Hello!')]));
    final session = await engine.newSession();
    final end = await engine.ask(session.id, 'Hi');

    expect(end.status, TurnStatus.complete);
    expect(end.text, 'Hello!');
    expect(engine.transcript(session.id), ['user: Hi', 'assistant: Hello!']);
    expect(
      [for (final event in engine.events) event.runtimeType],
      [
        SessionCreated,
        SessionStateChanged, // queued
        SessionStateChanged, // started
        TurnStarted,
        TextStreamed,
        UsageChanged,
        TurnCompleted,
        SessionStateChanged, // idle
      ],
    );
    expect(end.replyMessageId, isNotNull);
    expect(end.messageIds, [end.userMessageId, end.replyMessageId]);
    final states = engine.events.whereType<SessionStateChanged>().toList();
    expect(states[0].pending.single.status, AdmissionStatus.queued);
    expect(states[1].pending.single.status, AdmissionStatus.started);
    expect(states[2].pending, isEmpty);
    expect(engine.host.leases.held, isEmpty);
    expect(
      engine.prompts.find(end.admissionId)!.outcome,
      AdmissionOutcome.completed,
    );
  });

  test('usage and cost are stored with the answer', () async {
    final engine = TestEngine();
    final session = await engine.newSession();
    await engine.ask(session.id, 'Hi');
    final stored = engine.sessions.find(session.id)!;
    expect(stored.usage.input, 10);
    expect(stored.usage.output, 5);
    expect(stored.usage.calls, 1);
    expect(stored.contextTokens, greaterThan(0));
  });

  test('tools run after the answer that asks for them is stored', () async {
    late final TestEngine engine;
    late final String sessionId;
    final tool = FakeTool(
      'read',
      handler: (arguments, context) async {
        final rows = engine.store.messages.history(sessionId);
        expect(rows.last.message.toolCalls.single.name, 'read');
        return const ToolResult(text: 'The file says 42.');
      },
    );
    engine = TestEngine(
      tools: [tool],
      llm: FakeLlm(
        replies: [
          FakeLlm.callTool('read', {'path': 'a.txt'}, text: 'I look it up.'),
          FakeLlm.say('It is 42.'),
        ],
      ),
    );
    final session = await engine.newSession();
    sessionId = session.id;
    final end = await engine.ask(session.id, 'What is in a.txt?');

    expect(end.text, 'It is 42.');
    expect(tool.calls, [
      {'path': 'a.txt'},
    ]);
    expect(engine.transcript(session.id), [
      'user: What is in a.txt?',
      'assistant: I look it up.',
      'tool: The file says 42.',
      'assistant: It is 42.',
    ]);
    expect(
      [for (final event in engine.events.skip(4)) event.runtimeType],
      [
        TextStreamed,
        ToolCallDrafted,
        SegmentSealed,
        UsageChanged,
        ToolStarted,
        ToolCompleted,
        TextStreamed,
        TextStreamed,
        UsageChanged,
        TurnCompleted,
        SessionStateChanged,
      ],
    );
    expect(engine.lastMessages.skip(1), [
      'assistant: I look it up.|<read {"path":"a.txt"}>',
      'tool: The file says 42.',
    ]);
  });

  test('nothing is done without the permission of the system', () async {
    late final TestEngine engine;
    void check() {
      expect(engine.host.leases.held.single.kind, WorkKind.turn);
    }

    engine = TestEngine(
      tools: [
        FakeTool(
          'read',
          handler: (_, _) async {
            check();
            return const ToolResult(text: 'done');
          },
        ),
      ],
      llm: FakeLlm(
        fallback: (request) {
          check();
          return request.messages.length == 1
              ? FakeLlm.callTool('read', {})(request)
              : FakeLlm.say('ok')(request);
        },
      ),
    );
    final session = await engine.newSession(title: null);
    final end = await engine.ask(session.id, 'Go');
    await engine.settled();
    expect(end.status, TurnStatus.complete);
    // One for the turn, one for the title.
    expect(engine.host.leases.all, hasLength(2));
    expect(engine.host.leases.held, isEmpty);
  });

  test('nothing runs when the answer cannot be stored', () async {
    final tool = FakeTool('read');
    final engine = TestEngine(
      tools: [tool],
      llm: FakeLlm(replies: [FakeLlm.callTool('read', {})]),
    );
    final session = await engine.newSession();
    engine.store.execute(
      'CREATE TRIGGER full BEFORE INSERT ON messages '
      "WHEN NEW.role = 'assistant' "
      "BEGIN SELECT RAISE(ABORT, 'disk full'); END",
    );
    final failed = await engine.ask(session.id, 'Hi');
    expect(failed.status, TurnStatus.error);
    expect(tool.calls, isEmpty);
    expect(engine.host.leases.held, isEmpty);

    // With room again, the prompt ends and the session goes on.
    engine.store.execute('DROP TRIGGER full');
    final end = await engine.ask(session.id, 'Again');
    expect(end.status, TurnStatus.complete);
    expect(
      engine.prompts.find(failed.admissionId)!.outcome,
      AdmissionOutcome.failed,
    );
  });

  group('unreadable arguments', () {
    test('with small mistakes are read as they were meant', () async {
      final tool = FakeTool('write');
      const state = ReplayState(
        format: 'chat',
        host: 'example.org',
        model: 'model',
        items: [
          {
            'state': {'reasoning_content': 'Hm.'},
          },
          {'part': 0},
        ],
      );
      final engine = TestEngine(
        tools: [tool],
        llm: FakeLlm(
          replies: [
            (request) => Stream.value(
              LlmCompleted(
                message: const LlmMessage(LlmRole.assistant, [
                  ToolCallPart(
                    id: 'a',
                    name: 'write',
                    argumentsJson:
                        '{"path": "shopping.md", "content": "milk\nbread",}',
                  ),
                ], replay: state),
                finish: LlmFinish.toolCalls,
                usage: const LlmUsage(input: 1, output: 1, calls: 1),
                model: request.models.first,
              ),
            ),
            FakeLlm.say('Done.'),
          ],
        ),
      );
      final session = await engine.newSession();
      final end = await engine.ask(session.id, 'Write my shopping list');
      expect(end.status, TurnStatus.complete);
      expect(tool.calls.single, {
        'path': 'shopping.md',
        'content': 'milk\nbread',
      });
      expect(engine.llm.requests, hasLength(2));
      // The provider gets valid arguments back, and its own state with them.
      final answer = engine.llm.requests.last.messages.firstWhere(
        (message) => message.toolCalls.isNotEmpty,
      );
      expect(
        tryDecodeJsonObject(answer.toolCalls.single.argumentsJson),
        tool.calls.single,
      );
      expect(answer.replay?.items, state.items);
    });

    test('are asked for again once without a trace', () async {
      final tool = FakeTool('read');
      final engine = TestEngine(
        tools: [tool],
        llm: FakeLlm(
          replies: [
            _badCall(),
            FakeLlm.callTool('read', {'path': 'b'}),
            FakeLlm.say('Done.'),
          ],
        ),
      );
      final session = await engine.newSession();
      final end = await engine.ask(session.id, 'Go');
      expect(end.status, TurnStatus.complete);
      expect(tool.calls, hasLength(1));
      expect(engine.transcript(session.id), [
        'user: Go',
        'assistant: ',
        'tool: done',
        'assistant: Done.',
      ]);
    });

    test('are explained to the model after that', () async {
      final engine = TestEngine(
        tools: [FakeTool('read')],
        llm: FakeLlm(
          replies: [
            for (var i = 0; i < 2; i++) _badCall(),
            FakeLlm.say('I give up.'),
          ],
        ),
      );
      final session = await engine.newSession();
      final end = await engine.ask(session.id, 'Go');
      expect(end.text, 'I give up.');
      expect(engine.lastMessages.skip(1), [
        // The broken text would be refused by the provider for ever.
        'assistant: <read {}>',
        'tool: ${ToolNote.invalidArguments}',
      ]);
    });

    test('end the turn after four such answers', () async {
      final engine = TestEngine(
        tools: [FakeTool('read')],
        llm: FakeLlm(fallback: _badCall()),
      );
      final session = await engine.newSession();
      final end = await engine.ask(session.id, 'Go');
      expect(end.status, TurnStatus.error);
      expect(end.failure!.failure, LlmFailure.incompleteResponse);
      expect(engine.llm.requests, hasLength(4));
    });

    test('of one call keep its neighbour from running', () async {
      final read = FakeTool('read');
      final engine = TestEngine(
        tools: [read],
        llm: FakeLlm(
          replies: [
            for (var i = 0; i < 2; i++)
              FakeLlm.callTools(const [
                ToolCallPart(id: 'a', name: 'read', argumentsJson: '{}'),
                ToolCallPart(id: 'b', name: 'read', argumentsJson: '{"x'),
              ]),
            FakeLlm.say('ok'),
          ],
        ),
      );
      final session = await engine.newSession();
      await engine.ask(session.id, 'Go');
      expect(read.calls, isEmpty);
      final results = [
        for (final row in engine.store.messages.history(session.id))
          if (row.message.role == 'tool') row.message.text,
      ];
      expect(results.first, contains(ToolNote.badNeighbour));
      expect(results.last, ToolNote.invalidArguments);
    });
  });

  test('an unknown tool is reported three times, then the turn ends', () async {
    final engine = TestEngine(
      llm: FakeLlm(fallback: FakeLlm.callTool('nope', {})),
    );
    final session = await engine.newSession();
    final end = await engine.ask(session.id, 'Go');
    expect(end.status, TurnStatus.error);
    expect(engine.llm.requests, hasLength(4));
    expect(
      engine.transcript(session.id).where((line) => line.contains('no tool')),
      hasLength(4),
    );
  });

  test('the variety and length an agent has go with its requests', () async {
    final engine = TestEngine(llm: FakeLlm(replies: [FakeLlm.say('Hi.')]));
    engine.agents.agents[0] = engine.agents.agents[0].copyWith(
      temperature: 0.2,
      maxOutputTokens: 2000,
    );
    final session = await engine.newSession();
    await engine.ask(session.id, 'Hello');
    final request = engine.llm.requests.single;
    expect(request.temperature, 0.2);
    expect(request.maxOutputTokens, 2000);
  });

  group('the output limit', () {
    test('is continued without a seam', () async {
      final engine = TestEngine(
        llm: FakeLlm(
          replies: [
            FakeLlm.cut('One '),
            FakeLlm.cut('two '),
            FakeLlm.say('three.'),
          ],
        ),
      );
      final session = await engine.newSession();
      final end = await engine.ask(session.id, 'Count');
      expect(end.text, 'One two three.');
      expect(engine.transcript(session.id), [
        'user: Count',
        'assistant: One two three.',
      ]);
      // The model reads its own pieces, each once.
      expect(engine.lastMessages.skip(1), [
        'assistant: One ',
        'user: ${Nudge.outputLimit}',
        'assistant: two ',
        'user: ${Nudge.outputLimit}',
      ]);
      final text = engine.events.whereType<TextStreamed>().toList();
      expect(text.map((event) => event.text).join(), 'One two three.');
      expect({for (final event in text) event.segment}, {0});
      for (var i = 1; i < text.length; i++) {
        expect(text[i].offset, text[i - 1].offset + text[i - 1].text.length);
      }
      // The next turn goes on from there.
      await engine.ask(session.id, 'Again');
      expect(engine.lastMessages.sublist(5), [
        'assistant: three.',
        startsWith('user: '),
      ]);
    });

    test('stops after four continuations', () async {
      final engine = TestEngine(llm: FakeLlm(fallback: FakeLlm.cut('x')));
      final session = await engine.newSession();
      final end = await engine.ask(session.id, 'Go');
      expect(end.status, TurnStatus.complete);
      expect(end.text, 'xxxxx');
      expect(end.limit, TurnLimit.output);
      expect(engine.llm.requests, hasLength(5));
    });

    test('is not asked for more of a loop', () async {
      final loop = 'I am checking the calendar again to be sure. ' * 700;
      final engine = TestEngine(
        llm: FakeLlm(replies: [FakeLlm.cut(loop, isLoop: true)]),
      );
      final session = await engine.newSession();
      final end = await engine.ask(session.id, 'What is on today?');
      expect(engine.llm.requests, hasLength(1));
      expect(end.status, TurnStatus.error);
      expect(
        modelTrouble(end.failure!, const Phrases()),
        contains('repeat itself'),
      );
      // What was shown stays, and the model gets one round of it back.
      expect(end.text, loop);
      await engine.ask(session.id, 'Hello?');
      expect(engine.lastMessages, hasLength(3));
      expect(engine.lastMessages[1], 'assistant: ${loop.substring(0, 45)}');
    });

    test('is not asked for more in a window that stays full', () async {
      final engine = TestEngine(
        llm: FakeLlm(fallback: FakeLlm.cut('The train', fillsWindow: true)),
      );
      final session = await engine.newSession();
      final end = await engine.ask(session.id, 'When?');
      // There is nothing to summarize, so what came is all there is.
      expect(end.status, TurnStatus.complete);
      expect(end.text, 'The train');
      expect(engine.llm.requests, hasLength(1));
    });

    test('never runs a call that was cut off', () async {
      final tool = FakeTool('read');
      final engine = TestEngine(
        tools: [tool],
        llm: FakeLlm(
          replies: [
            (request) async* {
              yield LlmCompleted(
                message: const LlmMessage(LlmRole.assistant, [
                  ToolCallPart(id: 'a', name: 'read', argumentsJson: '{}'),
                ]),
                finish: LlmFinish.length,
                usage: const LlmUsage(),
                model: request.models.first,
              );
            },
            FakeLlm.say('Shorter now.'),
          ],
        ),
      );
      final session = await engine.newSession();
      final end = await engine.ask(session.id, 'Go');
      expect(end.text, 'Shorter now.');
      expect(end.limit, isNull);
      expect(tool.calls, isEmpty);
      expect(engine.lastMessages.last, 'user: ${Nudge.cutToolCall(['read'])}');
    });

    const half = ToolCallPart(
      id: 'a',
      name: 'write_file',
      argumentsJson: '{"path": "book.md", "content": "Chapter',
    );

    for (final said in ['', 'I write the book now.']) {
      test('the model hears that its call was too large, after '
          '"$said"', () async {
        final tool = FakeTool('write_file');
        final engine = TestEngine(
          tools: [tool],
          llm: FakeLlm(
            replies: [
              FakeLlm.cut(said, calls: const [half]),
              FakeLlm.callTool('write_file', {'path': 'book.md'}),
              FakeLlm.say('Written.'),
            ],
          ),
        );
        final session = await engine.newSession();
        final end = await engine.ask(session.id, 'Write the book');
        expect(end.status, TurnStatus.complete);
        expect(end.text, 'Written.');
        expect(tool.calls, hasLength(1));
        expect(
          messagesOf(engine.llm.requests[1]).last,
          'user: ${Nudge.cutToolCall(['write_file'])}',
        );
      });

      test('a call that is always too large is an honest failure, after '
          '"$said"', () async {
        final tool = FakeTool('write_file');
        final engine = TestEngine(
          tools: [tool],
          llm: FakeLlm(fallback: FakeLlm.cut(said, calls: const [half])),
        );
        final session = await engine.newSession();
        final end = await engine.ask(session.id, 'Write the book');
        expect(end.status, TurnStatus.error);
        expect(end.failure!.message, contains('longer than its output limit'));
        expect(
          modelTrouble(end.failure!, const Phrases()),
          startsWith('The last step was not done'),
        );
        expect(end.text, said);
        expect(engine.llm.requests, hasLength(5));
        expect(tool.calls, isEmpty);
      });
    }

    test('another model may write the call that was always cut', () async {
      const other = ModelRef('other', 'model');
      final tool = FakeTool('write_file');
      final engine = TestEngine(
        tools: [tool],
        llm: FakeLlm(
          fallback: (request) => request.models.first != other
              ? FakeLlm.cut('Here it comes.', calls: const [half])(request)
              : tool.calls.isEmpty
              ? FakeLlm.callTool('write_file', {'path': 'book.md'})(request)
              : FakeLlm.say('Written.')(request),
        ),
      );
      engine.models.defaultFallbacks = const [other];
      final session = await engine.newSession();
      final end = await engine.ask(session.id, 'Write the book');
      expect(end.status, TurnStatus.complete);
      expect(end.text, 'Written.');
      expect(tool.calls, hasLength(1));
      expect(engine.llm.requests, hasLength(7));
    });
  });

  group('an empty answer', () {
    test('after a tool gets one reminder', () async {
      final engine = TestEngine(
        tools: [FakeTool('read')],
        llm: FakeLlm(
          replies: [
            FakeLlm.callTool('read', {}),
            FakeLlm.say(''),
            FakeLlm.say('Here it is.'),
          ],
        ),
      );
      final session = await engine.newSession();
      final end = await engine.ask(session.id, 'Go');
      expect(end.text, 'Here it is.');
      expect(engine.lastMessages.last, 'user: ${Nudge.emptyAfterTools}');
    });

    test('after thinking gets two reminders, then retries', () async {
      final engine = TestEngine(llm: FakeLlm(fallback: _thinkOnly()));
      final session = await engine.newSession();
      final end = await engine.ask(session.id, 'Go');
      expect(end.status, TurnStatus.error);
      // Two reminders, three retries and the first call.
      expect(engine.llm.requests, hasLength(6));
      expect(
        engine.lastMessages.where((m) => m == 'user: ${Nudge.thinkingOnly}'),
        hasLength(2),
      );
    });

    test('at the limit is asked for once more without thinking', () async {
      final tool = FakeTool('read');
      final engine = TestEngine(
        tools: [tool],
        llm: FakeLlm(
          replies: [
            FakeLlm.cut('', reasoning: 'Hmm.'),
            FakeLlm.callTool('read', {}),
            FakeLlm.cut('', reasoning: 'Hmm.'),
            FakeLlm.say('The second one.'),
          ],
        ),
      );
      engine.agents.agents.first = engine.agents.agents.first.copyWith(
        effort: ReasoningEffort.high,
      );
      final session = await engine.newSession();
      final end = await engine.ask(session.id, 'Which offer is the best?');
      expect(end.status, TurnStatus.complete);
      expect(end.text, 'The second one.');
      expect(engine.llm.requests.map((request) => request.effort), const [
        ReasoningEffort.high,
        ReasoningEffort.none,
        ReasoningEffort.high,
        ReasoningEffort.none,
      ]);
    });

    test('at the limit ends the turn the second time', () async {
      final engine = TestEngine(
        llm: FakeLlm(fallback: FakeLlm.cut('', reasoning: 'Hmm.')),
      );
      final session = await engine.newSession();
      final end = await engine.ask(session.id, 'Which offer is the best?');
      expect(end.status, TurnStatus.error);
      expect(
        modelTrouble(end.failure!, const Phrases()),
        contains('with thinking'),
      );
      expect(engine.llm.requests, hasLength(2));
    });

    test('at the limit twice goes to the next model', () async {
      const other = ModelRef('other', 'model');
      final engine = TestEngine(
        llm: FakeLlm(
          fallback: (request) => request.models.first == other
              ? FakeLlm.say('The second one.')(request)
              : FakeLlm.cut('', reasoning: 'Hmm.')(request),
        ),
      );
      engine.models.defaultFallbacks = const [other];
      final session = await engine.newSession();
      final end = await engine.ask(session.id, 'Which offer is the best?');
      expect(end.text, 'The second one.');
      expect(engine.llm.requests, hasLength(3));
      expect(engine.llm.requests.last.effort, isNot(ReasoningEffort.none));
    });

    test('at the limit does not end a text that was cut', () async {
      final engine = TestEngine(
        llm: FakeLlm(
          replies: [
            FakeLlm.cut('The second '),
            FakeLlm.cut('', reasoning: 'Hmm.'),
            FakeLlm.say('one.'),
          ],
        ),
      );
      final session = await engine.newSession();
      final end = await engine.ask(session.id, 'Which offer is the best?');
      expect(end.text, 'The second one.');
    });

    test('goes to a fallback only when the user chose one', () async {
      final engine = TestEngine(
        llm: FakeLlm(
          replies: [
            for (var i = 0; i < 4; i++) FakeLlm.say(''),
            FakeLlm.say('From the other one.'),
          ],
        ),
      );
      engine.models.defaultFallbacks = const [ModelRef('other', 'model')];
      final session = await engine.newSession();
      final end = await engine.ask(session.id, 'Go');
      expect(end.text, 'From the other one.');
      expect(engine.llm.requests.last.models, const [
        ModelRef('other', 'model'),
      ]);
    });

    test('after housekeeping uses what was said before it', () async {
      final engine = TestEngine(
        tools: [FakeTool('memory', toolset: 'memory')],
        llm: FakeLlm(
          replies: [
            FakeLlm.callTool('memory', {}, text: 'Noted, see you at eight.'),
            FakeLlm.say(''),
          ],
        ),
      );
      final session = await engine.newSession();
      final end = await engine.ask(session.id, 'Dinner at eight');
      expect(end.status, TurnStatus.complete);
      expect(end.text, 'Noted, see you at eight.');
      expect(
        engine.sessions.message(session.id, end.replyMessageId!)!.text,
        end.text,
      );
      expect(end.repeatsSegment, isTrue, reason: 'it was shown already');
      final next = await engine.ask(session.id, 'Thanks');
      expect(next.repeatsSegment, isFalse);
    });

    test('after housekeeping is not an answer to a later note', () async {
      late final TestEngine engine;
      engine = TestEngine(
        tools: [
          FakeTool(
            'memory',
            toolset: 'memory',
            handler: (arguments, context) async {
              if (arguments.isEmpty) {
                await engine.prompts.steer(
                  context.sessionId!,
                  'And when does the train leave?',
                  by: Principal.owner,
                );
              }
              return const ToolResult(text: 'Stored.');
            },
          ),
        ],
        llm: FakeLlm(
          replies: [
            FakeLlm.callTool('memory', {}, text: 'Noted, see you at eight.'),
            FakeLlm.callTool('memory', {'n': 2}, id: 'call_2'),
            FakeLlm.say(''),
            FakeLlm.say('At nine.'),
          ],
        ),
      );
      final session = await engine.newSession();
      final end = await engine.ask(session.id, 'Dinner at eight');
      expect(end.text, 'At nine.');
      expect(end.repeatsSegment, isFalse);
    });

    test('after housekeeping uses it also when the app was closed in '
        'between', () async {
      final home = newHome();
      final engine = TestEngine(
        home: home,
        tools: [FakeTool('memory', toolset: 'memory')],
        llm: FakeLlm(
          replies: [
            FakeLlm.callTool('memory', {}, text: 'Noted, see you at eight.'),
            FakeLlm.hang(),
          ],
        ),
      );
      final session = await engine.newSession();
      final admission = await engine.submit(session.id, 'Dinner at eight');
      await engine.until(() => engine.llm.requests.length == 2);
      final next = TestEngine(
        home: crashImage(home, 'killed'),
        seed: 2,
        tools: [FakeTool('memory', toolset: 'memory')],
        llm: FakeLlm(replies: [FakeLlm.say('\n')]),
      );
      final end = await next.turnEnd(admission.id);
      expect(end.text, 'Noted, see you at eight.');
      expect(end.repeatsSegment, isTrue);
      expect(next.llm.requests, hasLength(1));
    });
  });

  test('announced but missing tool calls are asked for once', () async {
    final engine = TestEngine(
      llm: FakeLlm(
        replies: [
          (request) async* {
            yield const TextDelta('I will search.');
            yield LlmCompleted(
              message: LlmMessage.assistant('I will search.'),
              finish: LlmFinish.toolCalls,
              usage: const LlmUsage(),
              model: request.models.first,
            );
          },
          FakeLlm.say('Found it.'),
        ],
      ),
    );
    final session = await engine.newSession();
    final end = await engine.ask(session.id, 'Go');
    expect(end.text, 'Found it.');
    expect(engine.lastMessages.last, 'user: ${Nudge.missingToolCall}');
  });

  group('an answer that only says what comes next', () {
    const announcement =
        "I'll check your calendar. Let me now read the events.";

    TestEngine engineOf(List<ScriptedReply> replies) => TestEngine(
      tools: [FakeTool('read')],
      llm: FakeLlm(replies: replies, fallback: FakeLlm.say(announcement)),
    );

    test('is followed by the deed', () async {
      final engine = engineOf([
        FakeLlm.say(announcement),
        FakeLlm.callTool('read', {'path': 'a'}),
        FakeLlm.say('Two meetings.'),
      ]);
      final session = await engine.newSession();
      final end = await engine.ask(session.id, 'What is on today?');
      expect(end.text, 'Two meetings.');
      expect(
        messagesOf(engine.llm.requests[1]).last,
        'user: ${Nudge.announcedAction}',
      );
      expect(engine.transcript(session.id), [
        'user: What is on today?',
        'assistant: $announcement',
        'assistant: ',
        'tool: done',
        'assistant: Two meetings.',
      ]);
    });

    test('is followed by the answer when the model marked it', () async {
      final engine = TestEngine(
        llm: FakeLlm(
          replies: [
            FakeLlm.say('Two offers are here.', isUnfinished: true),
            FakeLlm.say('The second one is the cheapest.'),
          ],
        ),
      );
      final session = await engine.newSession();
      final end = await engine.ask(session.id, 'Which offer is the best?');
      expect(end.text, 'The second one is the cheapest.');
      expect(engine.llm.requests, hasLength(2));
      expect(engine.lastMessages.last, 'user: ${Nudge.announcedAction}');
    });

    test('is the answer after all when a marked one comes alone', () async {
      final engine = TestEngine(
        llm: FakeLlm(
          fallback: FakeLlm.say('Two offers are here.', isUnfinished: true),
        ),
      );
      final session = await engine.newSession();
      final end = await engine.ask(session.id, 'Which offer is the best?');
      expect(end.status, TurnStatus.complete);
      expect(end.text, 'Two offers are here.');
      expect(engine.llm.requests, hasLength(3));
    });

    test('is the answer after two reminders', () async {
      final engine = engineOf([]);
      final session = await engine.newSession();
      final end = await engine.ask(session.id, 'What is on today?');
      expect(end.status, TurnStatus.complete);
      expect(end.text, announcement);
      expect(engine.llm.requests, hasLength(3));
    });

    test('is the answer when the model has nothing to add', () async {
      final engine = engineOf([FakeLlm.say(announcement), FakeLlm.say('')]);
      final session = await engine.newSession();
      final end = await engine.ask(session.id, 'What is on today?');
      expect(end.status, TurnStatus.complete);
      expect(end.text, announcement);
      expect(engine.llm.requests, hasLength(2));
      expect(engine.transcript(session.id), [
        'user: What is on today?',
        'assistant: $announcement',
      ]);
    });

    test(
      'is the answer when there is nothing worth telling after it',
      () async {
        final engine = engineOf([
          FakeLlm.say(announcement),
          FakeLlm.say(silentReply),
        ]);
        final session = await engine.newSession();
        final end = await engine.ask(session.id, 'What is on today?');
        expect(end.text, announcement);
        expect(end.isSilent, isFalse);
      },
    );

    test('is left alone when the agent has no tools', () async {
      final engine = TestEngine(
        llm: FakeLlm(fallback: FakeLlm.say(announcement)),
      );
      final session = await engine.newSession();
      await engine.ask(session.id, 'What is on today?');
      expect(engine.llm.requests, hasLength(1));
    });
  });

  test('a call that got lost on the way is asked for as well', () async {
    final tool = FakeTool('read');
    final engine = TestEngine(
      tools: [tool],
      llm: FakeLlm(
        replies: [
          (request) => Stream.value(
            LlmCompleted(
              message: const LlmMessage(LlmRole.assistant, []),
              finish: LlmFinish.toolCalls,
              usage: const LlmUsage(),
              model: request.models.first,
            ),
          ),
          FakeLlm.callTool('read', {'path': 'a'}),
          FakeLlm.say('Found it.'),
        ],
      ),
    );
    final session = await engine.newSession();
    final end = await engine.ask(session.id, 'Go');
    expect(end.text, 'Found it.');
    expect(tool.calls, hasLength(1));
    expect(
      messagesOf(engine.llm.requests[1]).last,
      'user: ${Nudge.missingToolCall}',
    );
  });

  test('the limit of calls asks for a summary, and tools stop', () async {
    final tool = FakeTool('read');
    var calls = 0;
    final engine = TestEngine(
      tools: [tool],
      llm: FakeLlm(
        fallback: (request) => ++calls <= 3
            ? FakeLlm.callTool('read', {'n': calls}, id: 'c$calls')(request)
            : FakeLlm.say('That is how far I got.')(request),
      ),
    );
    engine.config.values['agent.max_turns'] = 3;
    final session = await engine.newSession(maxTurns: 3);
    final end = await engine.ask(session.id, 'Go');
    expect(end.text, 'That is how far I got.');
    expect(end.limit, TurnLimit.steps);
    expect(tool.calls, hasLength(3));
    expect(engine.llm.requests, hasLength(4));
    expect(engine.lastMessages.last, 'user: ${Nudge.callLimit}');
  });

  group('a failure', () {
    test('leaves a note that the model never reads', () async {
      final engine = TestEngine(
        llm: FakeLlm(
          replies: [FakeLlm.fail(LlmFailure.billing), FakeLlm.say('Back.')],
        ),
      );
      final session = await engine.newSession();
      final end = await engine.ask(session.id, 'Go');
      expect(end.status, TurnStatus.error);
      expect(end.failure!.failure, LlmFailure.billing);
      final note = engine.sessions
          .messages(session.id, const MessageQuery())
          .messages
          .last;
      expect(note.displayKind, DisplayKind.failedTurn);
      expect(note.displayData['can_continue'], true);
      expect(note.displayData['failure'], 'billing');
      expect(
        engine.prompts.find(end.admissionId)!.outcome,
        AdmissionOutcome.failed,
      );

      await engine.ask(session.id, 'Again');
      expect(engine.lastMessages.join(), isNot(contains('Scripted')));
      expect(engine.lastMessages, hasLength(2));
    });

    test('of the connection after text goes on with the rest', () async {
      final engine = TestEngine(
        llm: FakeLlm(
          replies: [
            FakeLlm.fail(LlmFailure.network, partial: 'The answer '),
            FakeLlm.say('is 42.'),
          ],
        ),
      );
      final session = await engine.newSession();
      final end = await engine.ask(session.id, 'Go');
      expect(end.text, 'The answer is 42.');
      expect(engine.lastMessages.skip(1), [
        'assistant: The answer ',
        'user: ${Nudge.networkCut}',
      ]);
      expect(engine.transcript(session.id), [
        'user: Go',
        'assistant: The answer is 42.',
      ]);
    });

    test('of the connection gives up after four pieces', () async {
      final engine = TestEngine(
        llm: FakeLlm(fallback: FakeLlm.fail(LlmFailure.network, partial: 'x')),
      );
      final session = await engine.newSession();
      final end = await engine.ask(session.id, 'Go');
      expect(end.status, TurnStatus.error);
      expect(end.text, 'x\nx\nx\nx\nx');
      expect(engine.llm.requests, hasLength(5));
      expect(engine.transcript(session.id), [
        'user: Go',
        'assistant: x\nx\nx\nx\nx',
        'failed_turn: Scripted network',
      ]);
    });

    test('of a final kind after text keeps the text', () async {
      final engine = TestEngine(
        llm: FakeLlm(
          replies: [FakeLlm.fail(LlmFailure.auth, partial: 'So far')],
        ),
      );
      final session = await engine.newSession();
      final end = await engine.ask(session.id, 'Go');
      expect(end.status, TurnStatus.error);
      expect(engine.llm.requests, hasLength(1));
      expect(engine.transcript(session.id)[1], 'assistant: So far');
    });

    test('because of a picture leaves the pictures out once', () async {
      final engine = TestEngine(
        llm: FakeLlm(
          replies: [
            FakeLlm.fail(LlmFailure.imageTooLarge),
            FakeLlm.say('Without it, then.'),
          ],
        ),
      );
      final session = await engine.newSession();
      final end = await engine.ask(
        session.id,
        'What is this?',
        attachments: [photo],
      );
      expect(end.text, 'Without it, then.');
      expect(messagesOf(engine.llm.requests.first).first, contains('<media>'));
      expect(engine.lastMessages.join(), isNot(contains('<media>')));
    });

    group('because a picture is refused', () {
      bool hasPicture(LlmRequest request) =>
          messagesOf(request).join().contains('<media>');

      for (final (name, error) in const [
        (
          'in words we know',
          LlmException(LlmFailure.imageRefused, 'Too many images'),
        ),
        (
          'in others',
          LlmException(LlmFailure.formatError, 'Bad image in messages[0]'),
        ),
      ]) {
        test('$name does not end the conversation', () async {
          final engine = TestEngine(
            llm: FakeLlm(
              fallback: (request) => hasPicture(request)
                  ? Stream.error(error)
                  : FakeLlm.say('Hi.')(request),
            ),
          );
          final session = await engine.newSession();
          final first = await engine.ask(
            session.id,
            'Look',
            attachments: [photo],
          );
          expect(first.status, TurnStatus.complete);
          final next = await engine.ask(session.id, 'Never mind, say hi');
          expect(next.status, TurnStatus.complete);
          expect(engine.llm.requests, hasLength(3));
        });
      }

      test('leaves out the older ones first', () async {
        int picturesIn(LlmRequest request) =>
            '<media>'.allMatches(messagesOf(request).join()).length;
        final engine = TestEngine(
          llm: FakeLlm(
            fallback: (request) => picturesIn(request) > 1
                ? FakeLlm.fail(LlmFailure.imageRefused)(request)
                : FakeLlm.say('I see one.')(request),
          ),
        );
        final session = await engine.newSession();
        for (var i = 0; i < 3; i++) {
          final end = await engine.ask(
            session.id,
            'Look at number $i',
            attachments: [photo],
          );
          expect(end.status, TurnStatus.complete);
          expect(picturesIn(engine.llm.requests.last), 1);
          expect(
            messagesOf(engine.llm.requests.last).last,
            contains('<media>'),
          );
        }
      });

      test('keeps them when the refusal is about something else', () async {
        final engine = TestEngine(
          llm: FakeLlm(
            replies: [
              FakeLlm.fail(LlmFailure.formatError),
              FakeLlm.say('I see it.'),
            ],
          ),
        );
        final session = await engine.newSession();
        final first = await engine.ask(
          session.id,
          'Look',
          attachments: [photo],
        );
        expect(first.status, TurnStatus.error);
        await engine.ask(session.id, 'Again');
        expect(hasPicture(engine.llm.requests.last), isTrue);
      });
    });

    test('without a model says so', () async {
      final engine = TestEngine();
      engine.models.model = null;
      final session = await engine.newSession();
      final end = await engine.ask(session.id, 'Go');
      expect(end.failure!.failure, LlmFailure.notConfigured);
      expect(engine.llm.requests, isEmpty);
    });

    test('inside the app ends the turn, not the queue', () async {
      final engine = TestEngine(
        llm: FakeLlm(
          replies: [
            (_) => throw StateError('A bug'),
            FakeLlm.say('Still here.'),
          ],
        ),
      );
      final session = await engine.newSession();
      final first = await engine.submit(session.id, 'One');
      final second = await engine.submit(session.id, 'Two');
      expect((await engine.turnEnd(first.id)).status, TurnStatus.error);
      expect((await engine.turnEnd(second.id)).text, 'Still here.');
    });
  });

  group('the word for silence', () {
    test('is not shown, not delivered, and marks the turn', () async {
      final engine = TestEngine(
        llm: FakeLlm(replies: [FakeLlm.say(' [SILENT]\n', chunk: 3)]),
      );
      final session = await engine.newSession();
      final end = await engine.ask(
        session.id,
        'Anything?',
        deliver: const DeliveryTarget(channel: 'telegram', chatId: '7'),
      );
      expect(end.isSilent, isTrue);
      expect(end.text, isEmpty);
      expect(engine.count<TextStreamed>(), 0);
      expect(engine.store.deliveries.due(engine.kernel.now), isEmpty);
      expect(engine.transcript(session.id), ['user: Anything?']);
    });

    test('inside a longer answer is just text', () async {
      final engine = TestEngine(
        llm: FakeLlm(replies: [FakeLlm.say('[SILENT] is a word.', chunk: 2)]),
      );
      final session = await engine.newSession();
      final end = await engine.ask(session.id, 'Go');
      expect(end.isSilent, isFalse);
      expect(end.text, '[SILENT] is a word.');
    });
  });

  test('a reply and its delivery are stored together', () async {
    final engine = TestEngine();
    final session = await engine.newSession();
    const target = DeliveryTarget(channel: 'telegram', chatId: '7');
    engine.kernel.events.stream.where((event) => event is TurnCompleted).listen(
      (_) {
        final due = engine.store.deliveries.due(engine.kernel.now);
        expect(due.single.message.text, 'ok');
      },
    );
    final end = await engine.ask(session.id, 'Hi', deliver: target);
    final delivery = engine.store.deliveries.due(engine.kernel.now).single;
    expect(delivery.admissionId, end.admissionId);
    expect(delivery.sessionId, session.id);
    expect(engine.ledger.flushes, 1);
  });

  test('a limit says when it ends, and to others only when to try '
      'again', () async {
    Future<String> told(
      LlmFailure failure,
      Duration wait, {
      required bool isOwner,
    }) async {
      final engine = TestEngine(
        llm: FakeLlm(
          fallback: (_) => Stream.error(
            LlmException(failure, 'The plan is used up', retryAfter: wait),
          ),
        ),
      );
      final session = await engine.newSession(source: 'telegram');
      await engine.ask(
        session.id,
        'Hi',
        by: Principal(
          id: 'telegram:7',
          surface: Surface.directMessage,
          label: 'Ana',
          canApprove: isOwner,
        ),
        deliver: const DeliveryTarget(channel: 'telegram', chatId: '7'),
      );
      return engine.store.deliveries.due(engine.kernel.now).single.message.text;
    }

    const hours = Duration(hours: 3, minutes: 11, seconds: 30);
    final asked = TestEngine().kernel.now;
    final formats = const Phrases().formats;
    final end = asked.add(const Duration(hours: 3, minutes: 12));
    expect(end.day, asked.day);
    expect(
      await told(LlmFailure.rateLimit, hours, isOwner: true),
      'The limit of the AI provider is reached. It lasts until '
      '${formats.time(end)}.',
    );
    expect(
      await told(LlmFailure.rateLimit, hours, isOwner: false),
      'I cannot answer at the moment. Try again in 3 h 12 min.',
    );
    const days = Duration(days: 2, hours: 3, minutes: 5);
    expect(
      await told(LlmFailure.billing, days, isOwner: true),
      'There is no credit left at the AI provider. Add some there, or wait '
      'until ${const Phrases().moment(asked.add(days))}.',
    );
    expect(
      await told(LlmFailure.billing, days, isOwner: false),
      'I cannot answer at the moment. Try again in 2 d 4 h.',
    );
    // That is over before the message is read.
    expect(
      await told(
        LlmFailure.rateLimit,
        const Duration(seconds: 50),
        isOwner: false,
      ),
      contains('Try again in a moment.'),
    );
  });

  test('somebody on a channel hears about a failure, and only the owner '
      'why', () async {
    Future<String> told(LlmFailure failure, {bool isOwner = false}) async {
      final engine = TestEngine(llm: FakeLlm(fallback: FakeLlm.fail(failure)));
      final session = await engine.newSession(source: 'telegram');
      await engine.ask(
        session.id,
        'Hi',
        by: Principal(
          id: 'telegram:7',
          surface: Surface.directMessage,
          label: 'Ana',
          canApprove: isOwner,
        ),
        deliver: const DeliveryTarget(channel: 'telegram', chatId: '7'),
      );
      return engine.store.deliveries.due(engine.kernel.now).single.message.text;
    }

    expect(await told(LlmFailure.unknown), contains('Try again in a moment.'));
    // Trying again would never help.
    expect(await told(LlmFailure.billing), 'I cannot answer at the moment.');
    expect(
      await told(LlmFailure.billing, isOwner: true),
      'There is no credit left at the AI provider.',
    );
  });

  test('a failure is told in the language of the moment it is read', () async {
    final engine = TestEngine(
      llm: FakeLlm(fallback: FakeLlm.fail(LlmFailure.billing)),
    );
    final session = await engine.newSession();
    await engine.ask(session.id, 'Hi');
    String? shown() => engine.sessions
        .messages(session.id, const MessageQuery())
        .messages
        .last
        .displayText;
    expect(shown(), 'There is no credit left at the AI provider.');
    engine.host.phrases = const Phrases(
      language: 'de',
      translations: {
        'There is no credit left at the AI provider.': 'Das Guthaben ist leer.',
      },
    );
    expect(shown(), 'Das Guthaben ist leer.');
  });

  test('a chat whose first turn failed goes by what was asked, not by why it '
      'failed', () async {
    final engine = TestEngine(
      llm: FakeLlm(fallback: FakeLlm.fail(LlmFailure.billing)),
    );
    final session = await engine.newSession(title: null);
    await engine.ask(session.id, 'Plan a week in Lisbon for the four of us');
    await engine.settled();
    final chat = engine.sessions.find(session.id)!;
    expect(chat.title, 'Plan a week in Lisbon for the…');
    expect(chat.preview, 'Plan a week in Lisbon for the four of us');
    // Counted again, when a later message is taken back, it says the same.
    await engine.ask(session.id, 'And a day in Sintra');
    final later = engine.sessions
        .messages(session.id, const MessageQuery())
        .messages
        .lastWhere((row) => row.role == 'user');
    engine.store.messages.rewind(session.id, later.id);
    expect(engine.sessions.find(session.id)!.preview, chat.preview);
  });

  test('that name goes with the message when it is taken back', () async {
    final engine = TestEngine(
      llm: FakeLlm(
        replies: [FakeLlm.fail(LlmFailure.billing)],
        fallback: FakeLlm.say('Sure.'),
      ),
    );
    final session = await engine.newSession(title: null);
    await engine.ask(session.id, 'Book a flight to Rome');
    await engine.settled();
    final first = engine.sessions
        .messages(session.id, const MessageQuery())
        .messages
        .first;
    await engine.sessions.mutate(
      SessionMutation(
        sessionId: session.id,
        requestId: 'take back',
        change: RewindSession(first.id),
      ),
      by: Principal.owner,
    );
    await engine.ask(session.id, 'Plan a week in Lisbon');
    await engine.settled();
    expect(engine.sessions.find(session.id)!.title, isNot(contains('Rome')));
  });

  test(
    'so does a chat whose first answer the end of the app cut off',
    () async {
      final home = newHome();
      final first = TestEngine(
        home: home,
        llm: FakeLlm(
          fallback: FakeLlm.hang(partial: 'number 1, number 2, number 3, '),
        ),
      );
      final session = await first.newSession(title: null);
      final admission = await first.submit(session.id, 'Count slowly');
      await first.until(() => first.llm.requests.isNotEmpty);
      // Too long afterwards to go on by itself.
      final engine = TestEngine(
        home: crashImage(home, 'later'),
        clock: ManualClock(first.clock.now().add(const Duration(days: 1))),
        seed: 2,
      );
      expect(
        engine.prompts.find(admission.id)!.outcome,
        AdmissionOutcome.interrupted,
      );
      final chat = engine.sessions.find(session.id)!;
      expect(chat.title, 'Count slowly');
      expect(chat.preview, isNot(contains('closed')));
    },
  );
}
