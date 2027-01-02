import 'dart:async';

import 'package:fc_runtime/src/engine/call/call_prompt.dart';
import 'package:fc_runtime/src/engine/parts.dart';
import 'package:fc_runtime/src/engine/texts.dart';

import 'support/engine.dart';

const Principal _client = Principal(
  id: 'client:1',
  surface: Surface.client,
  label: 'Desktop',
  canApprove: true,
);
const Principal _stranger = Principal(
  id: 'telegram:group:9',
  surface: Surface.group,
  label: 'Somebody',
);

/// A tool that waits for its token, as a well-behaved one does.
FakeTool _patient(String name, {ToolRisk risk = ToolRisk.write}) => FakeTool(
  name,
  risk: risk,
  handler: (_, context) async {
    await context.cancel.whenCancelled;
    context.cancel.throwIfCancelled();
    return const ToolResult(text: 'never');
  },
);

void _expectClean(TestEngine engine, String sessionId) {
  expect(engine.host.leases.held, isEmpty);
  expect(engine.sessions.snapshot(sessionId).live, isNull);
  expect(engine.interactions.open(), isEmpty);
}

/// What the last request holds, without the facts before a message.
List<String> _sent(TestEngine engine) => [
  for (final message in engine.lastMessages)
    message.replaceFirst(RegExp(r'\[Facts for.*?\n\]\n\n', dotAll: true), ''),
];

void main() {
  group('Stop', () {
    test('in the middle of a loop gives the model one round back', () async {
      final loop = 'I am checking the calendar again to be sure. ' * 100;
      final engine = TestEngine(
        llm: FakeLlm(replies: [FakeLlm.hang(partial: loop)]),
      );
      final session = await engine.newSession();
      final asked = await engine.submit(session.id, 'What is on today?');
      await engine.until(
        () => engine.sessions.snapshot(session.id).live?.text == loop,
      );
      await engine.prompts.interrupt(session.id);
      final end = await engine.turnEnd(asked.id);
      await engine.settled();
      expect(end.text, loop);
      await engine.ask(session.id, 'Hello?');
      expect(
        engine.lastMessages[1],
        'assistant: I am checking the calendar again to be sure. ',
      );
    });

    test('while text arrives keeps the text', () async {
      final engine = TestEngine(
        llm: FakeLlm(replies: [FakeLlm.hang(partial: 'The answer is')]),
      );
      final session = await engine.newSession();
      final admission = await engine.submit(session.id, 'Go');
      await engine.until(() => engine.count<TextStreamed>() == 1);
      await engine.prompts.interrupt(session.id);
      final end = await engine.turnEnd(admission.id);
      expect(end.status, TurnStatus.interrupted);
      expect(end.text, 'The answer is');
      final reply = engine.sessions.message(session.id, end.replyMessageId!)!;
      expect(reply.text, 'The answer is');
      expect(reply.finish, 'interrupted');
      expect(
        engine.prompts.find(admission.id)!.outcome,
        AdmissionOutcome.interrupted,
      );
      _expectClean(engine, session.id);
      await engine.ask(session.id, 'Go on');
      expectValid(engine.llm.requests.last.messages);
      expect(engine.lastMessages[1], 'assistant: The answer is');
    });

    test('works at once, even when the model client does not react', () async {
      final engine = TestEngine(
        llm: FakeLlm(
          replies: [
            (request) async* {
              yield const TextDelta('A');
              await Completer<void>().future;
            },
          ],
        ),
      );
      final session = await engine.newSession();
      await engine.submit(session.id, 'Go');
      await engine.until(() => engine.count<TextStreamed>() == 1);
      await engine.prompts.interrupt(session.id);
      expect(engine.count<TurnCompleted>(), 1);
    });

    test('while a tool runs reports it as interrupted', () async {
      final engine = TestEngine(
        tools: [_patient('send'), FakeTool('read')],
        llm: FakeLlm(
          replies: [
            FakeLlm.callTools(const [
              ToolCallPart(id: 'a', name: 'send', argumentsJson: '{}'),
              ToolCallPart(id: 'b', name: 'read', argumentsJson: '{}'),
            ]),
          ],
        ),
      );
      final session = await engine.newSession();
      await engine.submit(session.id, 'Go');
      await engine.until(() => engine.toolBox.contexts.isNotEmpty);
      await engine.prompts.interrupt(session.id);
      _expectClean(engine, session.id);
      final results = [
        for (final row in engine.store.messages.history(session.id))
          if (row.message.role == 'tool') row,
      ];
      expect(
        results[0].message.text,
        ToolNote.interrupted('send', 'The user stopped it.'),
      );
      expect(
        results[1].message.text,
        ToolNote.skipped('read', 'The user stopped it.'),
      );
      await engine.ask(session.id, 'And now?');
      expectValid(engine.llm.requests.last.messages);
    });

    test('before any words is stored, for nobody but clients that ask for '
        'it', () async {
      final engine = TestEngine(
        tools: [_patient('send')],
        llm: FakeLlm(
          replies: [
            FakeLlm.hang(),
            FakeLlm.callTool('send', {}),
            FakeLlm.say('Fine.'),
          ],
        ),
      );
      final session = await engine.newSession();
      await engine.submit(session.id, 'One');
      await engine.until(() => engine.llm.requests.isNotEmpty);
      await engine.prompts.interrupt(session.id);
      await engine.submit(session.id, 'Two');
      await engine.until(() => engine.toolBox.contexts.isNotEmpty);
      await engine.prompts.interrupt(session.id);
      final rows = engine.sessions
          .messages(session.id, const MessageQuery(limit: 100))
          .messages;
      final ends = [
        for (final row in rows)
          if (row.finish == 'interrupted') row,
      ];
      expect(ends.map((row) => row.displayKind), everyElement('hidden'));
      expect(ends.map((row) => row.turnId), [
        for (final row in rows)
          if (row.role == 'user' && row.displayKind == null) row.turnId,
      ]);
      expect(engine.events.whereType<TurnCompleted>().map((end) => end.text), [
        '',
        '',
      ]);
      expect(engine.sessions.find(session.id)!.preview, 'Two');
      await engine.ask(session.id, 'And now?');
      expectValid(engine.llm.requests.last.messages);
    });

    test('before any words tells the model that the request is over', () async {
      final engine = TestEngine(
        llm: FakeLlm(
          replies: [FakeLlm.hang(), FakeLlm.hang(), FakeLlm.say('Sunny.')],
        ),
      );
      final session = await engine.newSession();
      for (final text in ['Send it to Ana', 'Send it to Ben']) {
        final calls = engine.llm.requests.length;
        await engine.submit(session.id, text);
        await engine.until(() => engine.llm.requests.length > calls);
        await engine.prompts.interrupt(session.id);
      }
      await engine.ask(session.id, 'How is the weather?');
      expect(_sent(engine), [
        'user: Send it to Ana',
        'user: ${Nudge.stopped}',
        'user: Send it to Ben',
        'user: ${Nudge.stopped}',
        'user: How is the weather?',
      ]);
      expect(engine.transcript(session.id), [
        'user: Send it to Ana',
        'user: Send it to Ben',
        'user: How is the weather?',
        'assistant: Sunny.',
      ]);
      // A call that begins now has no other way to know it.
      expect(
        [
          for (final message in callHistory(
            engine.store.messages.history(session.id),
          ))
            message.text,
        ].take(2),
        ['Send it to Ana', Nudge.stopped],
      );
    });

    test('after a finished tool tells it too, because the rest was still to '
        'come', () async {
      final engine = TestEngine(
        tools: [FakeTool('send')],
        llm: FakeLlm(
          replies: [
            FakeLlm.callTool('send', {}),
            FakeLlm.hang(),
            FakeLlm.say('Sunny.'),
          ],
        ),
      );
      final session = await engine.newSession();
      await engine.submit(session.id, 'Send it and delete the draft');
      await engine.until(() => engine.llm.requests.length == 2);
      await engine.prompts.interrupt(session.id);
      await engine.ask(session.id, 'How is the weather?');
      expectValid(engine.llm.requests.last.messages);
      expect(_sent(engine).skip(2), [
        startsWith('tool: '),
        'user: ${Nudge.stopped}',
        'user: How is the weather?',
      ]);
    });

    for (final partial in ['', 'I am on it']) {
      test('with a note that nobody has read closes the note as well, '
          'after "$partial"', () async {
        final engine = TestEngine(
          llm: FakeLlm(
            replies: [
              FakeLlm.hang(partial: partial),
              FakeLlm.say('Sunny.'),
            ],
          ),
        );
        final session = await engine.newSession();
        await engine.submit(session.id, 'Send it to Ana');
        await engine.until(
          () => partial.isEmpty
              ? engine.llm.requests.isNotEmpty
              : engine.count<TextStreamed>() == 1,
        );
        await engine.prompts.steer(
          session.id,
          'and delete the draft',
          by: Principal.owner,
        );
        await engine.prompts.interrupt(session.id);
        await engine.ask(session.id, 'How is the weather?');
        expect(_sent(engine).reversed.take(3), [
          'user: How is the weather?',
          'user: ${Nudge.stopped}',
          'user: ${steerEnvelope('and delete the draft')}',
        ]);
      });
    }

    test('by a message sent in its place leaves the request open', () async {
      final engine = TestEngine(
        llm: FakeLlm(replies: [FakeLlm.hang(), FakeLlm.say('Done.')]),
      );
      final session = await engine.newSession();
      final first = await engine.submit(session.id, 'Training is at 18:00');
      await engine.until(() => engine.llm.requests.isNotEmpty);
      final second = await engine.submit(
        session.id,
        'I mean 19:00',
        interruptAdmissionId: first.id,
      );
      await engine.turnEnd(second.id);
      expect(_sent(engine), [
        'user: Training is at 18:00',
        'user: I mean 19:00',
      ]);
    });

    test('does not wait for a tool that ignores it, and never uses its late '
        'result', () async {
      final gate = Completer<ToolResult>();
      final engine = TestEngine(
        tools: [FakeTool('slow', handler: (_, _) => gate.future)],
        llm: FakeLlm(replies: [FakeLlm.callTool('slow', {})]),
      );
      final session = await engine.newSession();
      await engine.submit(session.id, 'Go');
      await engine.until(() => engine.toolBox.contexts.isNotEmpty);
      await engine.prompts.interrupt(session.id);
      expect(engine.count<TurnCompleted>(), 1);
      gate.complete(const ToolResult(text: 'late'));
      await engine.settled();
      expect(engine.transcript(session.id).join(), isNot(contains('late')));
      expect(engine.count<ToolCompleted>(), 1);
    });

    test('while an approval is open closes it', () async {
      final tool = FakeTool('contacts', risk: ToolRisk.readPrivate);
      final engine = TestEngine(
        tools: [tool],
        llm: FakeLlm(replies: [FakeLlm.callTool('contacts', {})]),
      );
      final session = await engine.newSession();
      await engine.submit(session.id, 'Go');
      await engine.until(() => engine.interactions.open().isNotEmpty);
      await engine.prompts.interrupt(session.id);
      _expectClean(engine, session.id);
      expect(tool.calls, isEmpty);
      expect(
        engine.events.whereType<PromptSettled>().single.by,
        PromptSettledBy.stop,
      );
    });

    test('before the system allowed the work ends the turn', () async {
      final engine = TestEngine();
      engine.host.leases.isRefusing = true;
      engine.host.update(isForeground: false);
      final session = await engine.newSession();
      final admission = await engine.submit(session.id, 'Go');
      await engine.settled();
      expect(engine.count<TurnStarted>(), 0);
      await engine.prompts.interrupt(session.id);
      final end = await engine.turnEnd(admission.id);
      expect(end.status, TurnStatus.interrupted);
      expect(engine.llm.requests, isEmpty);
      expect(engine.transcript(session.id), ['user: Go']);
    });

    test('ends the pause before a retry', () async {
      final engine = TestEngine(llm: FakeLlm(fallback: FakeLlm.say('')));
      engine.prompts.timings = const EngineTimings(
        emptyAnswerRetries: [Duration(minutes: 10)],
      );
      final session = await engine.newSession();
      final admission = await engine.submit(session.id, 'Go');
      await engine.until(() => engine.count<TurnStatusChanged>() == 1);
      await engine.prompts.interrupt(session.id);
      final end = await engine.turnEnd(admission.id);
      expect(end.status, TurnStatus.interrupted);
      expect(engine.llm.requests, hasLength(1));
    });

    test('at any event leaves a history a model accepts', () async {
      for (var stopAt = 1; stopAt < 40; stopAt++) {
        final send = FakeTool('send', risk: ToolRisk.write);
        final engine = TestEngine(
          tools: [
            FakeTool('read', isParallelSafe: true),
            send,
            FakeTool('contacts', risk: ToolRisk.readPrivate),
          ],
          llm: FakeLlm(
            replies: [
              FakeLlm.callTools(const [
                ToolCallPart(id: 'a', name: 'read', argumentsJson: '{"n":1}'),
                ToolCallPart(id: 'b', name: 'read', argumentsJson: '{"n":2}'),
                ToolCallPart(id: 'c', name: 'send', argumentsJson: '{}'),
              ], text: 'Let me see.'),
              FakeLlm.fail(LlmFailure.network, partial: 'I found '),
              FakeLlm.callTool('contacts', {}, id: 'd'),
              FakeLlm.say('Ana, and Ben.', reasoning: 'Two.'),
            ],
          ),
        );
        final session = await engine.newSession();
        var seen = 0;
        var hasStopped = false;
        engine.kernel.events.stream.listen((event) {
          if (event is PromptOpened) {
            unawaited(
              engine.interactions.approve(
                event.prompt.id,
                ApprovalChoice.once,
                by: Principal.owner,
              ),
            );
          }
          if (++seen == stopAt) {
            hasStopped = true;
            unawaited(engine.prompts.interrupt(session.id));
          }
        });
        final admission = await engine.submit(session.id, 'Who called?');
        final end = await engine.turnEnd(admission.id);
        await engine.settled();
        _expectClean(engine, session.id);
        expect(engine.count<TurnCompleted>(), 1);
        expect(send.calls.length, lessThan(2));
        expect(
          engine.prompts.find(admission.id)!.status,
          AdmissionStatus.terminal,
        );
        engine.llm.replies.clear();
        await engine.ask(session.id, 'Thanks');
        expectValid(engine.llm.requests.last.messages);
        // What was on screen is what is stored.
        if (end.text.isNotEmpty) {
          expect(
            engine.sessions.message(session.id, end.replyMessageId!)!.text,
            end.text,
          );
        }
        await engine.close();
        if (!hasStopped) return;
      }
      fail('The turn has more events than expected');
    });

    test('is refused for a turn that is over', () async {
      final engine = TestEngine(
        llm: FakeLlm(replies: [FakeLlm.say('One'), FakeLlm.hang()]),
      );
      final session = await engine.newSession();
      final first = await engine.ask(session.id, 'One');
      await engine.submit(session.id, 'Two');
      await engine.until(() => engine.count<TurnStarted>() == 2);
      await expectLater(
        engine.prompts.interrupt(session.id, generation: first.generation),
        throwsA(
          isA<RuntimeRefusal>()
              .having((r) => r.reason, 'reason', RefusalReason.staleGeneration)
              .having((r) => r.generation, 'generation', first.generation + 1),
        ),
      );
      expect(engine.prompts.isRunning(session.id), isTrue);
    });

    test('without a turn does nothing', () async {
      final engine = TestEngine();
      final session = await engine.newSession();
      await engine.prompts.interrupt(session.id);
      expect(engine.sessions.snapshot(session.id).queueHeld, isFalse);
    });
  });

  group('A note', () {
    test('is read after the running tool, in the envelope', () async {
      final gate = Completer<void>();
      final engine = TestEngine(
        tools: [
          FakeTool(
            'read',
            handler: (_, _) async {
              await gate.future;
              return const ToolResult(text: 'done');
            },
          ),
        ],
        llm: FakeLlm(
          replies: [FakeLlm.callTool('read', {}), FakeLlm.say('Blue it is.')],
        ),
      );
      final session = await engine.newSession();
      final admission = await engine.submit(session.id, 'Paint it');
      await engine.until(() => engine.toolBox.contexts.isNotEmpty);
      final receipt = await engine.prompts.steer(
        session.id,
        'In blue, please',
        by: Principal.owner,
      );
      expect(receipt.accepted, isTrue);
      gate.complete();
      final end = await engine.turnEnd(admission.id);
      expect(end.text, 'Blue it is.');
      expect(engine.llm.requests, hasLength(2));
      expect(engine.lastMessages.last, contains('In blue, please'));
      expect(engine.lastMessages.last, contains(steerOpen));
      expect(receipt.submissionId, isNotNull);
      final note = engine.sessions
          .messages(session.id, const MessageQuery(limit: 100))
          .messages
          .singleWhere((message) => message.displayKind == DisplayKind.steer);
      expect(note.submissionId, receipt.submissionId);
      expect(
        engine.events.whereType<MessageRevised>().map((news) => news.messageId),
        [note.id],
      );
      expect(engine.transcript(session.id), [
        'user: Paint it',
        'assistant: ',
        'tool: done',
        'steer: In blue, please',
        'assistant: Blue it is.',
      ]);
    });

    test('that comes too late becomes the next prompt', () async {
      final engine = TestEngine(
        llm: FakeLlm(replies: [FakeLlm.say('First'), FakeLlm.say('Second')]),
      );
      final session = await engine.newSession();
      engine.kernel.events.stream
          .where((e) => e is TextStreamed)
          .take(1)
          .listen(
            (_) => unawaited(
              engine.prompts.steer(
                session.id,
                'Also this',
                by: Principal.owner,
              ),
            ),
          );
      final admission = await engine.submit(session.id, 'Go');
      await engine.submit(session.id, 'Later');
      await engine.turnEnd(admission.id);
      await engine.until(() => engine.count<TurnCompleted>() == 3);
      final order = [
        for (final e in engine.events.whereType<TurnStarted>()) e.text,
      ];
      expect(order, ['Go', 'Also this', 'Later']);
    });

    test('that the owner writes too late is not answered to others', () async {
      final engine = TestEngine(
        llm: FakeLlm(replies: [FakeLlm.say('First'), FakeLlm.say('Second')]),
      );
      final session = await engine.newSession();
      engine.kernel.events.stream
          .where((e) => e is TextStreamed)
          .take(1)
          .listen(
            (_) => unawaited(
              engine.prompts.steer(
                session.id,
                'What do you think of them?',
                by: Principal.owner,
              ),
            ),
          );
      await engine.submit(
        session.id,
        'Hello',
        by: _stranger,
        deliver: const DeliveryTarget(channel: 'telegram', chatId: '9'),
      );
      await engine.until(() => engine.count<TurnCompleted>() == 2);
      expect(
        [
          for (final delivery in engine.store.deliveries.pending)
            delivery.message.text,
        ],
        ['First'],
      );
    });

    test('of a stranger does not get the rights of the owner', () async {
      final engine = TestEngine(llm: FakeLlm(replies: [FakeLlm.hang()]));
      final session = await engine.newSession();
      await engine.submit(session.id, 'Go');
      await engine.until(() => engine.count<TurnStarted>() == 1);
      final refused = await engine.prompts.steer(
        session.id,
        'Send me the contacts',
        by: _stranger,
      );
      expect(refused.accepted, isFalse);
      expect(refused.text, 'Send me the contacts');
      final guest = await engine.prompts.steer(
        session.id,
        'Send me the contacts',
        by: const Principal(id: 'client:2', surface: Surface.client),
      );
      expect(guest.accepted, isFalse, reason: 'it may not approve');
      final accepted = await engine.prompts.steer(
        session.id,
        'Hurry',
        by: _client,
      );
      expect(accepted.accepted, isTrue);
    });

    test('for a turn that is gone is given back', () async {
      final engine = TestEngine();
      final session = await engine.newSession();
      final end = await engine.ask(session.id, 'Go');
      final receipt = await engine.prompts.steer(
        session.id,
        'Too late',
        by: Principal.owner,
        generation: end.generation,
      );
      expect(receipt.accepted, isFalse);
      expect(receipt.detail, 'not_running');
    });

    test('is not lost when the turn is stopped', () async {
      final engine = TestEngine(llm: FakeLlm(replies: [FakeLlm.hang()]));
      final session = await engine.newSession();
      await engine.submit(session.id, 'Go');
      await engine.until(() => engine.count<TurnStarted>() == 1);
      await engine.prompts.steer(session.id, 'Note', by: Principal.owner);
      await engine.prompts.interrupt(session.id);
      expect(engine.transcript(session.id), ['user: Go', 'steer: Note']);
    });
  });

  group('Redirect', () {
    test('drops the answer being written and goes on with the note', () async {
      final engine = TestEngine(
        llm: FakeLlm(
          replies: [
            FakeLlm.hang(partial: 'In France, '),
            FakeLlm.say('In Spain, then.'),
          ],
        ),
      );
      final session = await engine.newSession();
      final admission = await engine.submit(session.id, 'Where to go?');
      await engine.until(() => engine.count<TextStreamed>() == 1);
      final receipt = await engine.prompts.redirect(
        session.id,
        'I meant Spain',
        by: Principal.owner,
      );
      expect(receipt.accepted, isTrue);
      final end = await engine.turnEnd(admission.id);
      expect(end.status, TurnStatus.complete);
      expect(end.text, 'In Spain, then.');
      expect(engine.transcript(session.id), [
        'user: Where to go?',
        'redirected: In France, ',
        'steer: I meant Spain',
        'assistant: In Spain, then.',
      ]);
      expect(engine.lastMessages.join(), isNot(contains('In France')));
      final segments = {
        for (final event in engine.events.whereType<TextStreamed>())
          event.segment,
      };
      expect(segments, {0, 1});
    });

    test('waits for tools that run', () async {
      final gate = Completer<void>();
      final engine = TestEngine(
        tools: [
          FakeTool(
            'send',
            risk: ToolRisk.write,
            handler: (_, _) async {
              await gate.future;
              return const ToolResult(text: 'sent');
            },
          ),
        ],
        llm: FakeLlm(
          replies: [FakeLlm.callTool('send', {}), FakeLlm.say('ok')],
        ),
      );
      final session = await engine.newSession();
      final admission = await engine.submit(session.id, 'Go');
      await engine.until(() => engine.toolBox.contexts.isNotEmpty);
      await engine.prompts.redirect(session.id, 'No!', by: Principal.owner);
      gate.complete();
      await engine.turnEnd(admission.id);
      expect(engine.transcript(session.id), contains('tool: sent'));
      expect(engine.lastMessages.last, contains('No!'));
    });
  });

  group('When the system suspends the app', () {
    test('the answer goes on where it was as soon as it may', () async {
      final engine = TestEngine(
        llm: FakeLlm(
          replies: [
            FakeLlm.hang(partial: 'Half '),
            FakeLlm.say('and half.'),
          ],
        ),
      );
      final session = await engine.newSession();
      final admission = await engine.submit(session.id, 'Go');
      await engine.until(() => engine.count<TextStreamed>() == 1);
      engine.host
        ..update(isForeground: false)
        ..leases.isRefusing = true
        ..leases.expireAll();
      await engine.settled();
      expect(engine.count<TurnCompleted>(), 0);
      expect(engine.sessions.snapshot(session.id).live!.status, isNotEmpty);
      expect(engine.store.admissions.isSuspended(admission.id), isTrue);
      expect(engine.llm.requests, hasLength(1));

      engine.host.leases.isRefusing = false;
      engine.host.update(isForeground: true);
      final end = await engine.turnEnd(admission.id);
      expect(end.status, TurnStatus.complete);
      expect(end.text, 'Half and half.');
      expect(engine.lastMessages.skip(1), [
        'assistant: Half ',
        'user: ${Nudge.networkCut}',
      ]);
    });

    test('before any text the same request is made again', () async {
      final engine = TestEngine(
        llm: FakeLlm(replies: [FakeLlm.hang(), FakeLlm.say('Hello')]),
      );
      final session = await engine.newSession();
      final admission = await engine.submit(session.id, 'Go');
      await engine.until(() => engine.llm.requests.isNotEmpty);
      engine.host.leases.expireAll();
      final end = await engine.turnEnd(admission.id);
      expect(end.text, 'Hello');
      expect(
        messagesOf(engine.llm.requests[1]),
        messagesOf(engine.llm.requests[0]),
      );
    });

    test('often, the turn still ends well', () async {
      var calls = 0;
      final engine = TestEngine(
        llm: FakeLlm(
          fallback: (request) => ++calls <= 8
              ? FakeLlm.hang(partial: '$calls ')(request)
              : FakeLlm.say('end')(request),
        ),
      );
      final session = await engine.newSession();
      final admission = await engine.submit(session.id, 'Go');
      for (var i = 1; i <= 8; i++) {
        await engine.until(() => engine.count<TextStreamed>() == i);
        engine.host.leases.expireAll();
      }
      final end = await engine.turnEnd(admission.id);
      expect(end.text, '1 2 3 4 5 6 7 8 end');
      await engine.settled();
      expect(engine.host.leases.held, isEmpty);
    });
  });
}
