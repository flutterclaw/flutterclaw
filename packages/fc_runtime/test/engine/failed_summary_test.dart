import 'dart:async';

import 'package:fc_runtime/src/engine/texts.dart';

import 'support/engine.dart';
import 'support/long_chats.dart';

/// A chat that is due for a summary and has room left.
const int _due = 26;

/// One that fills its window.
const int _full = 31;

const Map<String, LlmFailure> _passing = {
  'an overloaded provider': LlmFailure.overloaded,
  'a limit': LlmFailure.rateLimit,
  'a broken provider': LlmFailure.serverError,
  'a slow one': LlmFailure.timeout,
  'no network': LlmFailure.network,
  'a connection that is not safe': LlmFailure.tls,
  'no credit': LlmFailure.billing,
  'a key that expired': LlmFailure.auth,
};

void main() {
  group('Without a summary the messages stay, because of', () {
    for (final (name, reply) in [
      for (final MapEntry(:key, :value) in _passing.entries)
        (key, FakeLlm.fail(value)),
      ('a refusal', FakeLlm.say('I am sorry, I cannot help with that.')),
      ('an empty answer', FakeLlm.say('')),
    ]) {
      test(name, () async {
        final engine = engineOf(summary: reply);
        final session = await engine.newSession();
        engine.talk(session.id, _due);
        final end = await engine.ask(session.id, 'And now?');
        expect(end.status, TurnStatus.complete);
        expect(engine.summaries, 1);
        expect(engine.count<SessionMutated>(), 0);
        final messages = engine.lastMessages;
        expect(messages.first, contains('question 0 '));
        expect(messages.last, contains('And now?'));
        expect(engine.host.leases.held, isEmpty);
      });
    }
  });

  test('nobody is asked again for a while, and nothing is said about '
      'it', () async {
    final engine = engineOf(summary: FakeLlm.fail(LlmFailure.overloaded));
    final session = await engine.newSession();
    engine.talk(session.id, _due);
    await engine.ask(session.id, 'One');
    expect(engine.announcements, 1);
    await engine.ask(session.id, 'Two');
    expect(engine.summaries, 1);
    expect(engine.announcements, 1);

    engine.llm.fallback = engineOf().llm.fallback;
    engine.clock.advance(const Duration(minutes: 1));
    await engine.ask(session.id, 'Three');
    expect(engine.summaries, 2);
    expect(engine.lastMessages.first, contains('Lisbon in May.'));
  });

  test('a limit that does not pass is asked about less and less', () async {
    final engine = engineOf(summary: FakeLlm.fail(LlmFailure.rateLimit));
    final session = await engine.newSession();
    engine.talk(session.id, _due);
    for (final (minutes, asked) in [
      (0, 1),
      (1, 2),
      (1, 2),
      (4, 3),
      (14, 3),
      (1, 4),
    ]) {
      engine.clock.advance(Duration(minutes: minutes));
      await engine.ask(session.id, 'And now?');
      expect(engine.summaries, asked);
    }
  });

  test('a failure does not count as a summary in vain', () async {
    var calls = 0;
    late final TestEngine engine;
    engine = engineOf(
      summary: (request) => (engine.summaries < 5
          ? FakeLlm.fail(LlmFailure.overloaded)
          : FakeLlm.say(goodSummary))(request),
      chat: (request) => (++calls < 7
          ? FakeLlm.callTools([
              ToolCallPart(
                id: 'c$calls',
                name: 'read',
                argumentsJson: '{"n":$calls}',
              ),
            ], usage: countedIn(request))
          : FakeLlm.say('Done.', usage: countedIn(request)))(request),
      tools: [
        FakeTool(
          'read',
          handler: (_, _) async {
            engine.clock.advance(const Duration(minutes: 15));
            return const ToolResult(text: 'a page');
          },
        ),
      ],
    );
    final session = await engine.newSession();
    engine.talk(session.id, _due);
    final end = await engine.ask(session.id, 'Read them');
    expect(end.text, 'Done.');
    expect(engine.summaries, 5);
    expect(engine.lastMessages.first, contains('Lisbon in May.'));
  });

  test('what was remembered beside it is shown, and the same messages are '
      'not looked through again', () async {
    final remembered = Completer<void>();
    final engine = engineOf(
      summary: (request) async* {
        await remembered.future;
        await pumpEventQueue();
        yield* FakeLlm.fail(LlmFailure.overloaded)(request);
      },
      review: FakeLlm.callTools(const [
        ToolCallPart(id: 'm1', name: 'memory', argumentsJson: '{}'),
      ]),
      tools: [
        FakeTool(
          'memory',
          handler: (_, _) async {
            if (!remembered.isCompleted) remembered.complete();
            return const ToolResult(text: 'Saved.');
          },
        ),
      ],
    );
    final session = await engine.newSession();
    engine.talk(session.id, _due);
    await engine.ask(session.id, 'And now?');
    expect(engine.count<SessionMutated>(), 0);
    expect(
      [
        for (final message
            in engine.sessions
                .messages(session.id, const MessageQuery(limit: 1000))
                .messages)
          if (message.displayKind == DisplayKind.aside) message.text,
      ],
      ['', 'Saved.'],
    );

    engine.llm.fallback = engineOf().llm.fallback;
    engine.clock.advance(const Duration(minutes: 1));
    await engine.ask(session.id, 'Three');
    expect(engine.count<SessionMutated>(), 1);
    final reviews = engine.asked(LlmPurpose.memoryReview).map(messagesOf);
    expect(
      reviews.where((review) => review.join().contains('question 0 ')),
      hasLength(1),
    );
  });

  group('With no room left', () {
    test('the messages are replaced by rules', () async {
      final engine = engineOf(summary: FakeLlm.fail(LlmFailure.overloaded));
      final session = await engine.newSession();
      engine.talk(session.id, _full);
      final end = await engine.ask(session.id, 'And now?');
      expect(end.status, TurnStatus.complete);
      final summary = engine.lastMessages.first;
      expect(summary, contains(historicalTaskHeading));
      expect(summary, contains('## Completed Actions'));
      // People read that it is not a real one. It is theirs to know, and the
      // model is told by other means.
      final row = engine.store.messages.history(session.id).first.message;
      expect(row.text, startsWith('No model could write a summary'));
    });

    for (final failure in [LlmFailure.network, LlmFailure.tls]) {
      test('they stay when nothing answers here (${failure.name})', () async {
        final engine = engineOf(summary: FakeLlm.fail(failure));
        final session = await engine.newSession();
        engine.talk(session.id, _full);
        await engine.ask(session.id, 'And now?');
        expect(engine.count<SessionMutated>(), 0);
        expect(engine.lastMessages.first, contains('question 0 '));
      });
    }

    test('they stay when the phone lost its connection', () async {
      final engine = engineOf(summary: FakeLlm.fail(LlmFailure.timeout));
      final session = await engine.newSession();
      engine
        ..talk(session.id, _full)
        ..host.update(isOnline: false);
      await engine.ask(session.id, 'And now?');
      expect(engine.count<SessionMutated>(), 0);

      // The provider answers again, and says that it is too long. Then it can be
      // asked for a summary as well.
      engine.host.update(isOnline: true);
      final works = engineOf().llm.fallback;
      var isTooLong = true;
      engine.llm.fallback = (request) {
        if (request.purpose != LlmPurpose.turn || !isTooLong) {
          return works(request);
        }
        isTooLong = false;
        return FakeLlm.fail(LlmFailure.contextOverflow)(request);
      };
      await engine.ask(session.id, 'And now?');
      expect(engine.lastMessages.first, contains('Lisbon in May.'));
    });
  });

  group('A provider that refuses the length', () {
    TestEngine refusing(LlmFailure failure) {
      late final TestEngine engine;
      return engine = engineOf(
        window: 200000,
        summary: FakeLlm.fail(failure),
        chat: (request) => (engine.count<SessionMutated>() == 0
            ? FakeLlm.fail(LlmFailure.contextOverflow)
            : FakeLlm.say('Fits.'))(request),
      );
    }

    test('gets a summary made by rules', () async {
      final engine = refusing(LlmFailure.overloaded);
      final session = await engine.newSession();
      engine.talk(session.id, 60);
      final end = await engine.ask(session.id, 'And now?');
      expect(end.text, 'Fits.');
      expect(engine.lastMessages.first, contains('## Completed Actions'));
    });

    test('but not without a network, because nobody would answer', () async {
      final engine = refusing(LlmFailure.network);
      final session = await engine.newSession();
      engine.talk(session.id, 60);
      final end = await engine.ask(session.id, 'And now?');
      expect(end.status, TurnStatus.error);
      expect(end.failure!.failure, LlmFailure.contextOverflow);
      expect(engine.count<SessionMutated>(), 0);
      expect(
        engine.store.messages.history(session.id).first.message.text,
        startsWith('question 0 '),
      );
    });
  });

  group('At the request of the user', () {
    test('a failure is told, and nothing changes', () async {
      final engine = engineOf(summary: FakeLlm.fail(LlmFailure.overloaded));
      final session = await engine.newSession();
      engine.talk(session.id, _full);
      final before = engine.store.sessions.require(session.id);
      final receipt = await engine.compact(session.id);
      expect(receipt.status, MutationStatus.noop);
      expect(receipt.failure!.failure, LlmFailure.overloaded);
      expect(receipt.messageCount, _full * 2);
      expect(receipt.revision, before.revision);
      expect(engine.count<SessionMutated>(), 0);
      expect(engine.store.messages.history(session.id), hasLength(_full * 2));
      expect(engine.host.leases.held, isEmpty);

      // The same request tries again, also before the model had its rest.
      engine.llm.fallback = engineOf().llm.fallback;
      final again = await engine.compact(session.id);
      expect(again.status, MutationStatus.applied);
      expect(again.summary, goodSummary);
    });

    test('without an account it says so', () async {
      final engine = engineOf();
      engine.models.model = null;
      final session = await engine.newSession();
      engine.talk(session.id, _full);
      final receipt = await engine.compact(session.id);
      expect(receipt.failure!.failure, LlmFailure.notConfigured);
      expect(engine.llm.requests, isEmpty);
    });
  });
}
