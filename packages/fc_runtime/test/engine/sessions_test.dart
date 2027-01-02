import 'dart:async';

import 'support/engine.dart';

Matcher _refused(RefusalReason reason) =>
    throwsA(isA<RuntimeRefusal>().having((r) => r.reason, 'reason', reason));

void main() {
  late TestEngine engine;
  setUp(() => engine = TestEngine());

  var requests = 0;
  Future<MutationReceipt> change(
    String sessionId,
    SessionChange change, {
    String? requestId,
    int? revision,
    int? generation,
    Principal by = Principal.owner,
  }) => engine.sessions.mutate(
    SessionMutation(
      sessionId: sessionId,
      requestId: requestId ?? 'r${requests++}',
      change: change,
      expectedRevision: revision,
      expectedGeneration: generation,
    ),
    by: by,
  );

  group('Creating a session', () {
    test('twice with the same request gives the same one', () async {
      const request = NewSession(requestId: 'x', title: 'Trip');
      final first = await engine.sessions.create(request, by: Principal.owner);
      final again = await engine.sessions.create(request, by: Principal.owner);
      expect(again.id, first.id);
      expect(engine.count<SessionCreated>(), 1);
      expect(first.id, matches(r'^20270104_090000_[0-9a-f]{8}$'));
    });

    test('for an agent that does not exist is refused', () async {
      await expectLater(
        engine.sessions.create(
          const NewSession(requestId: 'x', agentId: 'nope'),
          by: Principal.owner,
        ),
        _refused(RefusalReason.notFound),
      );
    });

    test('outside the workspace of the agent is refused', () async {
      await expectLater(
        engine.sessions.create(
          const NewSession(requestId: 'x', workspace: '../../other'),
          by: Principal.owner,
        ),
        _refused(RefusalReason.invalidParams),
      );
    });

    test('for a key finds the one that is there', () async {
      const template = NewSession(requestId: 'x', key: 'telegram:7');
      final first = await engine.sessions.ofKey(
        'telegram:7',
        ifAbsent: template,
        by: Principal.system,
      );
      final again = await engine.sessions.ofKey(
        'telegram:7',
        ifAbsent: const NewSession(requestId: 'y', key: 'telegram:7'),
        by: Principal.system,
      );
      expect(again.id, first.id);
      await expectLater(
        engine.sessions.create(
          const NewSession(requestId: 'z', key: 'telegram:7'),
          by: Principal.owner,
        ),
        _refused(RefusalReason.admissionConflict),
      );
    });
  });

  group('A change', () {
    test('is made once, however often it is sent', () async {
      final session = await engine.newSession();
      final first = await change(
        session.id,
        const ChangeListing(title: 'Lisbon', isPinned: true),
        requestId: 'x',
      );
      expect(first.revision, session.revision + 1);
      final again = await change(
        session.id,
        const ChangeListing(title: 'Lisbon', isPinned: true),
        requestId: 'x',
      );
      expect(again.revision, first.revision);
      expect(engine.count<SessionMutated>(), 1);
      await expectLater(
        change(session.id, const ChangeListing(title: 'Porto'), requestId: 'x'),
        _refused(RefusalReason.admissionConflict),
      );
      final stored = engine.sessions.find(session.id)!;
      expect(stored.title, 'Lisbon');
      expect(stored.isPinned, isTrue);
    });

    test('based on an old state is refused with the new one', () async {
      final session = await engine.newSession();
      await change(session.id, const ChangeListing(isPinned: true));
      await expectLater(
        change(
          session.id,
          const ChangeListing(title: 'x'),
          revision: session.revision,
        ),
        throwsA(
          isA<RuntimeRefusal>()
              .having((r) => r.reason, 'reason', RefusalReason.revisionConflict)
              .having((r) => r.revision, 'revision', session.revision + 1),
        ),
      );
    });

    test('of nothing is a no-op', () async {
      final session = await engine.newSession();
      final receipt = await change(
        session.id,
        const ChangeListing(isPinned: false),
      );
      expect(receipt.status, MutationStatus.noop);
      expect(receipt.revision, session.revision);
    });

    test('of the history waits for no turn', () async {
      engine.llm.fallback = FakeLlm.hang();
      final session = await engine.newSession();
      await engine.submit(session.id, 'Go');
      await engine.until(() => engine.count<TurnStarted>() == 1);
      final id = engine.sessions
          .messages(session.id, const MessageQuery())
          .messages
          .first
          .id;
      for (final edit in [
        RewindSession(id),
        const ResetSession(),
        const DeleteSession(),
        const CompactSession(),
      ]) {
        await expectLater(
          change(session.id, edit, generation: 1),
          _refused(RefusalReason.sessionBusy),
        );
      }
      // The list entry can be changed at any time.
      await change(session.id, const ChangeListing(title: 'While it runs'));
      expect(engine.sessions.find(session.id)!.title, 'While it runs');
    });

    test('of the model during a turn counts from the next one', () async {
      final session = await engine.newSession();
      final gate = Completer<void>();
      engine.llm.fallback = (request) async* {
        await request.cancel.race(gate.future);
        yield LlmCompleted(
          message: LlmMessage.assistant('Done.'),
          finish: LlmFinish.stop,
          usage: const LlmUsage(input: 1, output: 1, calls: 1),
          model: request.models.first,
        );
      };
      await engine.submit(session.id, 'One');
      await engine.until(() => engine.llm.requests.length == 1);
      const other = ModelRef('fake', 'other-model');
      final model = await change(
        session.id,
        const ChangeModel(other),
        generation: 1,
      );
      final effort = await change(
        session.id,
        const ChangeEffort(ReasoningEffort.high),
      );
      expect(
        [model.status, effort.status],
        [MutationStatus.deferred, MutationStatus.deferred],
      );
      await engine.submit(session.id, 'Two');
      gate.complete();
      await engine.until(() => engine.count<TurnCompleted>() == 2);
      final [first, second] = engine.llm.requests;
      expect(first.models.first, fakeModel);
      expect(second.models.first, other);
      expect(second.effort, ReasoningEffort.high);
      expect(first.system.context, contains('fake-model'));
      expect(second.system.context, contains('other-model'));
      final later = await change(session.id, const ChangeModel(null));
      expect(later.status, MutationStatus.applied);
    });

    test('of the history by a client must name what it is based on', () async {
      const client = Principal(
        id: 'client:1',
        surface: Surface.client,
        label: 'Desktop',
      );
      final session = await engine.newSession();
      await expectLater(
        change(session.id, const DeleteSession(), by: client),
        _refused(RefusalReason.invalidParams),
      );
      await engine.ask(session.id, 'Hi');
      await expectLater(
        change(
          session.id,
          const DeleteSession(),
          by: client,
          generation: session.generation,
        ),
        _refused(RefusalReason.staleGeneration),
      );
      expect(engine.sessions.find(session.id), isNotNull);
    });
  });

  test('rewinding takes back a message and what came after it', () async {
    final session = await engine.newSession();
    await engine.ask(session.id, 'One');
    final end = await engine.ask(session.id, 'Two');
    final receipt = await change(
      session.id,
      RewindSession(end.userMessageId!),
      generation: end.generation,
    );
    expect(receipt.removedMessages, 2);
    expect(receipt.generation, end.generation + 1);
    expect(engine.transcript(session.id), ['user: One', 'assistant: ok']);
    await engine.ask(session.id, 'Three');
    expect(engine.lastMessages.join(), isNot(contains('Two')));
    await expectLater(
      change(
        session.id,
        RewindSession(end.replyMessageId!),
        generation: receipt.generation + 1,
      ),
      _refused(RefusalReason.invalidParams),
    );
  });

  test('a branch continues on its own', () async {
    final session = await engine.newSession(title: 'Trip');
    final first = await engine.ask(session.id, 'One');
    await engine.ask(session.id, 'Two');
    final receipt = await change(
      session.id,
      BranchSession(throughMessageId: first.replyMessageId),
    );
    final branch = engine.sessions.find(receipt.targetSessionId!)!;
    expect(branch.title, 'Trip (2)');
    expect(branch.parentId, session.id);
    expect(receipt.copiedMessages, 2);
    await engine.ask(branch.id, 'Other way');
    expect(engine.transcript(branch.id), [
      'user: One',
      'assistant: ok',
      'user: Other way',
      'assistant: ok',
    ]);
    expect(engine.transcript(session.id), hasLength(4));
    // The branch profits from the prompt cache of its parent.
    expect(
      engine.llm.requests.last.system.context,
      engine.llm.requests.first.system.context,
    );
  });

  test('resetting starts a new session under the same key, and takes the '
      'queue along', () async {
    final session = await engine.newSession(key: 'telegram:7');
    engine.llm.fallback = FakeLlm.hang();
    await engine.submit(session.id, 'One');
    final waiting = await engine.submit(session.id, 'Two');
    await engine.until(() => engine.count<TurnStarted>() == 1);
    await engine.prompts.interrupt(session.id);
    engine.llm.fallback = FakeLlm.say('ok');
    final receipt = await change(session.id, const ResetSession());
    final next = receipt.targetSessionId!;
    expect(next, isNot(session.id));
    expect(engine.sessions.findByKey('telegram:7')!.id, next);
    expect(engine.sessions.resolve(session.id), next);
    expect(engine.toolBox.forgotten, contains(session.id));
    final end = await engine.turnEnd(waiting.id);
    expect(end.sessionId, next);
    expect(engine.lastMessages, hasLength(1));
    // Somebody who still holds the old id is taken to the new session.
    await engine.ask(session.id, 'Three');
    expect(engine.transcript(next), hasLength(4));
  });

  test('deleting removes everything, and says so to a retry', () async {
    final session = await engine.newSession();
    await engine.ask(session.id, 'One');
    await change(session.id, const ChangeListing(isPinned: true));
    await expectLater(
      change(session.id, const DeleteSession(keepPinned: true)),
      _refused(RefusalReason.sessionPinned),
    );
    final receipt = await change(
      session.id,
      const DeleteSession(),
      requestId: 'd',
    );
    expect(receipt.deletedIds, [session.id]);
    expect(engine.sessions.find(session.id), isNull);
    expect(engine.sessions.search('One'), isEmpty);
    final again = await change(
      session.id,
      const DeleteSession(),
      requestId: 'd',
    );
    expect(again.deletedIds, [session.id]);
    final event = engine.events.whereType<SessionMutated>().last;
    expect(event.session, isNull);
  });

  test('another model is used from the next turn on', () async {
    final session = await engine.newSession();
    await engine.ask(session.id, 'One');
    const other = ModelRef('other', 'big');
    await change(session.id, const ChangeModel(other));
    await engine.ask(session.id, 'Two');
    expect(engine.llm.requests.last.models, [other]);
    expect(engine.llm.requests.last.system.context, contains('$other'));
  });

  test('a workspace stays inside that of the agent', () async {
    final session = await engine.newSession();
    await change(session.id, const ChangeWorkspace('site'));
    expect(
      engine.sessions.find(session.id)!.workspace,
      '/data/agents/default/workspace/site',
    );
    await expectLater(
      change(session.id, const ChangeWorkspace('/etc')),
      _refused(RefusalReason.invalidParams),
    );
  });

  test('imported messages are stored once', () async {
    final session = await engine.newSession();
    final messages = [
      MessageRecord(
        id: 0,
        sessionId: session.id,
        role: 'user',
        at: DateTime.utc(2026),
        text: 'From before',
        externalId: 'm1',
      ),
    ];
    final ids = await engine.sessions.append(session.id, messages);
    expect(await engine.sessions.append(session.id, messages), ids);
    expect(engine.transcript(session.id), ['user: From before']);
    await engine.ask(session.id, 'Hi');
    expect(engine.lastMessages.first, 'user: From before');
  });

  test('the search finds titles and texts, each session once', () async {
    final a = await engine.newSession(title: 'Lisbon');
    final b = await engine.newSession(title: 'Other');
    await engine.ask(a.id, 'Hotels in Lisbon?');
    await engine.ask(b.id, 'Is Lisbon warm?');
    final hits = engine.sessions.search('lisbon');
    expect([for (final hit in hits) hit.session.id], [a.id, b.id]);
    expect(hits.last.messageId, isNotNull);
    expect(engine.sessions.search('lisbon', limit: 1, offset: 1), hasLength(1));
    expect(engine.sessions.search('  '), isEmpty);
  });

  test('parts of words are found where nothing has the words', () async {
    final part = await engine.newSession(title: 'Insurance');
    await engine.ask(part.id, 'Was kostet die Krankenversicherung?');
    List<String> found(String text, {int offset = 0}) => [
      for (final hit in engine.sessions.search(text, offset: offset))
        hit.session.id,
    ];
    expect(found('versicherung'), [part.id]);
    final whole = await engine.newSession(title: 'Versicherung');
    expect(found('versicherung'), [whole.id]);
    expect(found('versicherung', offset: 1), isEmpty);
  });

  test('an unread mark follows the replies', () async {
    final session = await engine.newSession();
    engine.clock.advance(const Duration(seconds: 1));
    await engine.ask(session.id, 'Hi');
    expect(engine.sessions.find(session.id)!.isUnread, isTrue);
    engine.clock.advance(const Duration(seconds: 1));
    await change(session.id, const ChangeListing(isUnread: false));
    expect(engine.sessions.find(session.id)!.isUnread, isFalse);
  });

  group('A title', () {
    ScriptedReply titled(ScriptedReply title) =>
        (request) => request.purpose == LlmPurpose.title
        ? title(request)
        : FakeLlm.say('Sure.')(request);

    Future<String?> titleAfter(
      ScriptedReply title,
      String prompt, {
      String source = SessionSource.app,
      String? contactName,
    }) async {
      engine.llm.fallback = titled(title);
      final session = await engine.newSession(
        title: null,
        source: source,
        contactName: contactName,
      );
      await engine.ask(session.id, prompt);
      await engine.settled();
      return engine.sessions.find(session.id)!.title;
    }

    test('is made after the first exchange, and only then', () async {
      final title = await titleAfter(
        FakeLlm.say('{"title": "Wochenende in Lissabon"}'),
        'Plane ein Wochenende in Lissabon',
      );
      expect(title, 'Wochenende in Lissabon');
      final event = engine.events.whereType<SessionTitled>().single;
      expect(event.title, title);
      final id = event.sessionId!;
      final request = engine.llm.requests.last;
      expect(request.purpose, LlmPurpose.title);
      expect(request.pacing, CachePacing.oneShot);
      await engine.ask(id, 'Weiter');
      expect(
        engine.llm.requests.where((r) => r.purpose == LlmPurpose.title),
        hasLength(1),
      );
      expect(engine.host.leases.held, isEmpty);
    });

    test('falls back to the first words', () async {
      expect(
        await titleAfter(
          FakeLlm.fail(LlmFailure.serverError),
          'What is\nthe best way to get to the airport tonight?',
        ),
        'What is the best way to get…',
      );
    });

    test('is not an answer to the message', () async {
      expect(
        await titleAfter(
          FakeLlm.say('Sure! The best way is by train.\nIt takes an hour.'),
          'Airport?',
        ),
        'Airport?',
      );
    });

    test('of the user always wins', () async {
      late final String id;
      engine.llm.fallback = (request) {
        if (request.purpose == LlmPurpose.title) {
          unawaited(change(id, const ChangeListing(title: 'Mine')));
          return FakeLlm.say('{"title": "Theirs"}')(request);
        }
        return FakeLlm.say('ok')(request);
      };
      id = (await engine.newSession(title: null)).id;
      await engine.ask(id, 'Hi');
      await engine.settled();
      expect(engine.sessions.find(id)!.title, 'Mine');
      expect(engine.count<SessionTitled>(), 0);
    });

    test('is not made for contacts and routines', () async {
      final reply = FakeLlm.say('{"title": "X"}');
      expect(await titleAfter(reply, 'Hi', contactName: 'Ana'), isNull);
      expect(await titleAfter(reply, 'Hi', source: SessionSource.cron), isNull);
      expect(engine.llm.requests, hasLength(2));
    });
  });
}
