import 'dart:async';

import 'support/engine.dart';

ToolCallPart _call(String id, String name, [JsonMap arguments = const {}]) =>
    ToolCallPart(id: id, name: name, argumentsJson: canonicalJson(arguments));

void main() {
  test('calls that cannot disturb each other run together, three at most, and '
      'their results keep the order of the calls', () async {
    final gates = <String, Completer<void>>{};
    var running = 0;
    var most = 0;
    final tool = FakeTool(
      'read',
      isParallelSafe: true,
      handler: (arguments, _) async {
        most = ++running > most ? running : most;
        final gate = gates[arguments['id']! as String] = Completer();
        await gate.future;
        running--;
        return ToolResult(text: 'result ${arguments['id']}');
      },
    );
    final engine = TestEngine(
      tools: [tool],
      llm: FakeLlm(
        replies: [
          FakeLlm.callTools([
            for (final id in const ['1', '2', '3', '4'])
              _call(id, 'read', {'id': id}),
          ]),
          FakeLlm.say('Done.'),
        ],
      ),
    );
    final session = await engine.newSession();
    final admission = await engine.submit(session.id, 'Go');
    await engine.until(() => gates.length == 3);
    await engine.settled();
    expect(gates.keys, ['1', '2', '3']);
    gates['3']!.complete();
    await engine.until(() => gates.length == 4);
    gates['4']!.complete();
    await engine.settled();
    gates['1']!.complete();
    gates['2']!.complete();
    await engine.turnEnd(admission.id);

    expect(most, 3);
    expect(
      [
        for (final event in engine.events.whereType<ToolCompleted>())
          event.callId,
      ],
      ['3', '4', '1', '2'],
    );
    expectValid(engine.llm.requests.last.messages);
    expect(engine.lastMessages.skip(2), [
      'tool: result 1',
      'tool: result 2',
      'tool: result 3',
      'tool: result 4',
    ]);
  });

  test('a phone that saves energy runs fewer tools at a time', () async {
    for (final (percent, limit) in [(80, 3), (15, 2), (3, 1)]) {
      var running = 0;
      var most = 0;
      final engine = TestEngine(
        tools: [
          FakeTool(
            'read',
            isParallelSafe: true,
            handler: (_, _) async {
              running++;
              if (running > most) most = running;
              await Future<void>.delayed(const Duration(milliseconds: 2));
              running--;
              return const ToolResult(text: 'done');
            },
          ),
        ],
        llm: FakeLlm(
          replies: [
            FakeLlm.callTools([
              for (var i = 0; i < 5; i++)
                ToolCallPart(id: 'c$i', name: 'read', argumentsJson: '{}'),
            ]),
          ],
        ),
      );
      engine.host.update(batteryPercent: percent);
      final session = await engine.newSession();
      await engine.ask(session.id, 'Read');
      expect(most, limit, reason: '$percent %');
    }
  });

  test('a call that changes something waits for the ones before it', () async {
    final log = <String>[];
    FakeTool tool(String name, {required bool isParallelSafe}) => FakeTool(
      name,
      isParallelSafe: isParallelSafe,
      handler: (_, _) async {
        log.add('$name starts');
        await Future<void>.delayed(Duration.zero);
        log.add('$name ends');
        return const ToolResult(text: 'ok');
      },
    );
    final engine = TestEngine(
      tools: [
        tool('read', isParallelSafe: true),
        tool('write', isParallelSafe: false),
      ],
      llm: FakeLlm(
        replies: [
          FakeLlm.callTools([
            _call('1', 'read'),
            _call('2', 'write'),
            _call('3', 'read'),
          ]),
          FakeLlm.say('Done.'),
        ],
      ),
    );
    final session = await engine.newSession();
    await engine.ask(session.id, 'Go');
    expect(log, [
      'read starts',
      'read ends',
      'write starts',
      'write ends',
      'read starts',
      'read ends',
    ]);
  });

  test('missing and repeated call ids are replaced', () async {
    final engine = TestEngine(
      tools: [FakeTool('read')],
      llm: FakeLlm(
        replies: [
          FakeLlm.callTools([
            _call('', 'read', {'n': 1}),
            _call('x', 'read', {'n': 2}),
            _call('x', 'read', {'n': 3}),
          ]),
          FakeLlm.say('Done.'),
        ],
      ),
    );
    final session = await engine.newSession();
    await engine.ask(session.id, 'Go');
    expectValid(engine.llm.requests.last.messages);
    final ids = [
      for (final event in engine.events.whereType<ToolStarted>()) event.callId,
    ];
    expect(ids.toSet(), hasLength(3));
    expect(ids[1], 'x');
  });

  test('the same id in two rounds belongs to two calls', () async {
    final engine = TestEngine(
      tools: [FakeTool('read')],
      llm: FakeLlm(
        replies: [
          FakeLlm.callTool('read', {'n': 1}),
          FakeLlm.callTool('read', {'n': 2}),
          FakeLlm.say('Done.'),
        ],
      ),
    );
    final session = await engine.newSession();
    await engine.ask(session.id, 'Go');
    expectValid(engine.llm.requests.last.messages);
    expect(engine.count<ToolCompleted>(), 2);
  });

  test('who asked and from where reaches the tool unchanged', () async {
    const ana = Principal(
      id: 'telegram:7',
      surface: Surface.directMessage,
      label: 'Ana',
    );
    final engine = TestEngine(
      tools: [FakeTool('read')],
      llm: FakeLlm(
        replies: [FakeLlm.callTool('read', {}), FakeLlm.say('Done.')],
      ),
    );
    final session = await engine.newSession(source: 'telegram');
    await engine.ask(session.id, 'Go', by: ana);
    final context = engine.toolBox.contexts.single;
    expect(context.principal.id, ana.id);
    expect(context.principal.surface, Surface.directMessage);
    expect(context.principal.label, 'Ana');
    expect(context.sessionId, session.id);
    expect(context.workspace, session.workspace);
  });

  test('progress is passed on while the tool runs, not after it', () async {
    void Function(ToolProgress progress)? report;
    final engine = TestEngine(
      tools: [
        FakeTool(
          'read',
          handler: (_, context) async {
            report = context.onProgress;
            context.onProgress!(const ToolProgress(message: 'Half way'));
            return const ToolResult(text: 'done');
          },
        ),
      ],
      llm: FakeLlm(
        replies: [FakeLlm.callTool('read', {}), FakeLlm.say('Done.')],
      ),
    );
    final session = await engine.newSession();
    await engine.ask(session.id, 'Go');
    report!(const ToolProgress(message: 'Late'));
    expect(
      engine.events.whereType<ToolProgressed>().single.progress.message,
      'Half way',
    );
  });

  test('a new to-do list is announced once, and is in the snapshot', () async {
    late final TestEngine engine;
    engine = TestEngine(
      tools: [
        FakeTool(
          'todo_list',
          toolset: 'planning',
          handler: (arguments, context) async {
            engine.store.sessions.saveTodos(context.sessionId!, const [
              TodoItem(id: '1', text: 'Buy milk', status: 'pending'),
            ]);
            return const ToolResult(text: '1 item');
          },
        ),
      ],
      llm: FakeLlm(
        replies: [
          FakeLlm.callTool('todo_list', {'a': 1}),
          FakeLlm.callTool('todo_list', {'a': 2}),
          FakeLlm.say('Done.'),
        ],
      ),
    );
    final session = await engine.newSession();
    await engine.ask(session.id, 'Go');
    final event = engine.events.whereType<TodosChanged>().single;
    expect(event.todos.single.text, 'Buy milk');
    expect(engine.sessions.snapshot(session.id).todos.single.text, 'Buy milk');
  });

  test('pictures a tool made for the user are part of the reply', () async {
    const picture = MediaPart(
      mimeType: 'image/png',
      blob: BlobRef(path: '/data/blobs/ab/abc', sha256: 'abc', bytes: 9),
    );
    ToolResult result(String text) =>
        ToolResult(text: text, media: const [picture]);
    final engine = TestEngine(
      tools: [
        FakeTool('image_generate', handler: (_, _) async => result('drawn')),
        FakeTool('camera', handler: (_, _) async => result('seen')),
      ],
      llm: FakeLlm(
        replies: [
          FakeLlm.callTool('camera', {}, id: 'a'),
          FakeLlm.callTool('image_generate', {}, id: 'b'),
          FakeLlm.say('Here you are.'),
        ],
      ),
    );
    final session = await engine.newSession();
    final end = await engine.ask(
      session.id,
      'Draw',
      deliver: const DeliveryTarget(channel: 'telegram', chatId: '7'),
    );
    expect(end.media, hasLength(1));
    final delivery = engine.store.deliveries.due(engine.kernel.now).single;
    expect(delivery.message.media, hasLength(1));
  });

  test('a file that a tool gives to the user goes with the answer', () async {
    final engine = TestEngine(
      tools: [
        FakeTool(
          'hand_over',
          handler: (_, _) async => const ToolResult(
            text: 'ok',
            media: [
              MediaPart(
                mimeType: 'image/jpeg',
                blob: BlobRef(path: '/data/blobs/b1', sha256: 'b1', bytes: 9),
              ),
            ],
            isForUser: true,
          ),
        ),
      ],
      llm: FakeLlm(
        replies: [
          FakeLlm.callTool('hand_over', {}, id: 'a'),
          FakeLlm.say('Here it is.'),
        ],
      ),
    );
    final session = await engine.newSession();
    await engine.ask(
      session.id,
      'Send it',
      deliver: const DeliveryTarget(channel: 'telegram', chatId: '7'),
    );
    final delivery = engine.store.deliveries.due(engine.kernel.now).single;
    expect(delivery.message.media, hasLength(1));
  });

  test('a call whose answer was lost is stored as unknown', () async {
    final engine = TestEngine(
      tools: [
        FakeTool(
          'order',
          handler: (_, _) async =>
              const ToolResult.error('No answer.', isUnknown: true),
        ),
      ],
      llm: FakeLlm(
        replies: [
          FakeLlm.callTool('order', {}, id: 'a'),
          FakeLlm.say('I do not know whether it worked.'),
        ],
      ),
    );
    final session = await engine.newSession();
    await engine.ask(session.id, 'Order it');
    final transcript = engine.store.transcript;
    // It counts as begun, but nobody says that it was done.
    expect(transcript.begunCalls(session.id).single.name, 'order');
    expect(transcript.wasExecuted(session.id, 'a', 0), isFalse);
  });
}
