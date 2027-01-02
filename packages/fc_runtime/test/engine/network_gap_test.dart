import 'package:fc_runtime/src/engine/parts.dart';

import 'support/engine.dart';

const Principal _friend = Principal(
  id: 'telegram:7',
  surface: Surface.directMessage,
);
const DeliveryTarget _toFriend = DeliveryTarget(
  channel: 'telegram',
  chatId: '7',
);
final ScriptedReply _offline = FakeLlm.fail(LlmFailure.network);

void main() {
  test('a request says who has answered since the turn began', () async {
    final engine = TestEngine(tools: [FakeTool('look')]);
    engine.llm.replies
      ..add(FakeLlm.callTool('look', const {}))
      ..add(FakeLlm.say('Done.'));
    final session = await engine.newSession();
    await engine.ask(session.id, 'Look');
    expect(
      [for (final request in engine.llm.requests) request.answeredBy],
      [
        isEmpty,
        {fakeModel.provider},
      ],
    );
  });

  group('A phone without a network', () {
    late FakeTool search;
    late TestEngine engine;
    late String sessionId;

    setUp(() async {
      search = FakeTool('web_search');
      engine = TestEngine(tools: [search]);
      sessionId = (await engine.newSession()).id;
      engine.host.update(isOnline: false);
      engine.llm.replies
        ..add(FakeLlm.callTool('web_search', const {}))
        ..add(_offline)
        ..add(FakeLlm.say('Here is the plan.'));
    });

    bool isMarked(String id) => engine.store.admissions.isSuspended(id);

    /// Asks for the plan and returns when its turn waits.
    Future<Admission> begin({
      Principal by = Principal.owner,
      DeliveryTarget? deliver,
    }) async {
      final admission = await engine.submit(
        sessionId,
        'Write the plan',
        by: by,
        deliver: deliver,
      );
      await engine.until(
        () => isMarked(admission.id) && engine.host.leases.held.isEmpty,
        reason: 'the turn waits without a lease',
      );
      await engine.settled();
      return admission;
    }

    test('lets the work go on by itself when it is back', () async {
      final admission = await begin();
      expect(engine.events.whereType<TurnCompleted>(), isEmpty);
      expect(
        engine.events.whereType<TurnStatusChanged>().last.kind,
        'waiting_network',
      );
      engine.host.update(isOnline: true);
      final end = await engine.turnEnd(admission.id);
      expect(end.status, TurnStatus.complete);
      expect(end.text, 'Here is the plan.');
      expect(search.calls, hasLength(1));
      expect(engine.llm.requests, hasLength(3));
      expect(isMarked(admission.id), isFalse);
      await engine.settled();
      expect(engine.host.leases.held, isEmpty);
    });

    test('is nothing to apologize for to somebody in a messenger', () async {
      final admission = await begin(by: _friend, deliver: _toFriend);
      expect(engine.messagesToSend, isEmpty);
      engine.host.update(isOnline: true);
      await engine.turnEnd(admission.id);
      await engine.settled();
      expect(engine.messagesToSend, ['Here is the plan.']);
    });

    test('ends the turn when it stays away for too long', () async {
      engine.prompts.timings = const EngineTimings(
        networkPatienceInMessenger: Duration.zero,
      );
      final admission = await engine.submit(
        sessionId,
        'Write the plan',
        by: _friend,
        deliver: _toFriend,
      );
      final end = await engine.turnEnd(admission.id);
      expect(end.failure!.failure, LlmFailure.network);
      await engine.settled();
      expect(engine.messagesToSend, [startsWith('Something went wrong')]);
      expect(engine.host.leases.held, isEmpty);
    });

    test('does not keep Stop from working', () async {
      final admission = await begin();
      await engine.prompts.interrupt(sessionId);
      final end = await engine.turnEnd(admission.id);
      expect(end.status, TurnStatus.interrupted);
      engine.host.update(isOnline: true);
      await engine.settled();
      expect(engine.llm.requests, hasLength(2));
    });

    test('that comes back during the last attempt is asked again', () async {
      engine.llm.replies[1] = (request) {
        engine.host.update(isOnline: true);
        return _offline(request);
      };
      final end = await engine.ask(sessionId, 'Write the plan');
      expect(end.text, 'Here is the plan.');
    });

    test('lets a routine fail, which has a rule of its own', () async {
      final end = await engine.ask(
        sessionId,
        'Write the plan',
        by: const Principal(id: 'cron', surface: Surface.scheduled),
      );
      expect(end.failure!.failure, LlmFailure.network);
    });

    test('says at once that a server at home is out of reach', () async {
      engine.models.providers = [
        ProviderView(
          id: fakeModel.provider,
          name: 'Home',
          baseUrl: Uri.parse('http://192.168.1.4:11434'),
          auth: const {ProviderAuth.none},
          isConfigured: true,
          isLocal: true,
        ),
      ];
      final end = await engine.ask(sessionId, 'Write the plan');
      expect(end.failure!.failure, LlmFailure.network);
    });

    test('hands the turn to a server at home that answers', () async {
      const home = ModelRef('home', 'llama');
      engine.models.providers = [
        ProviderView(
          id: 'home',
          name: 'Home',
          baseUrl: Uri.parse('http://192.168.1.4:11434'),
          auth: const {ProviderAuth.none},
          isConfigured: true,
          isLocal: true,
        ),
      ];
      engine.models.defaultFallbacks = null;
      // It was online when the turn began, so nobody looked for one.
      engine.host.update(isOnline: true);
      engine.llm.replies[1] = (request) {
        engine.host.update(isOnline: false);
        return _offline(request);
      };
      engine.models.reachable['home'] = const [
        ModelInfo(ref: home, contextWindow: 200000, supportsTools: true),
      ];
      final end = await engine.ask(sessionId, 'Write the plan');
      expect(end.text, 'Here is the plan.');
      expect(engine.llm.requests.last.models.first, home);
    });

    test('takes no place from a chat that can be answered', () async {
      engine.llm.replies.clear();
      engine.llm.fallback = (request) =>
          (engine.host.status.isOnline ||
              request.messages.last.text.contains('At home')
          ? FakeLlm.say('Yes.')
          : _offline)(request);
      final waiting = <Admission>[];
      for (var i = 0; i < 3; i++) {
        final session = await engine.newSession();
        waiting.add(await engine.submit(session.id, 'Far away'));
      }
      await engine.until(() => waiting.every((one) => isMarked(one.id)));
      final end = await engine
          .ask(sessionId, 'At home')
          .timeout(const Duration(seconds: 5));
      expect(end.text, 'Yes.');

      engine.host.update(isOnline: true);
      for (final one in waiting) {
        expect((await engine.turnEnd(one.id)).status, TurnStatus.complete);
      }
    });

    test('lets only as many go on at once as there are places', () async {
      var running = 0;
      var most = 0;
      engine.llm.replies.clear();
      engine.llm.fallback = (request) async* {
        if (!engine.host.status.isOnline) {
          yield* _offline(request);
          return;
        }
        running++;
        if (running > most) most = running;
        await engine.settled();
        running--;
        yield* FakeLlm.say('Yes.')(request);
      };
      final waiting = <Admission>[];
      for (var i = 0; i < 5; i++) {
        final session = await engine.newSession();
        waiting.add(await engine.submit(session.id, 'Far away'));
      }
      await engine.until(() => waiting.every((one) => isMarked(one.id)));
      engine.host.update(isOnline: true);
      for (final one in waiting) {
        expect((await engine.turnEnd(one.id)).status, TurnStatus.complete);
      }
      expect(most, 3);
    });

    test('does not lose the work when the app ends meanwhile', () async {
      final home = newHome();
      engine = TestEngine(home: home, tools: [search]);
      sessionId = (await engine.newSession()).id;
      engine.host.update(isOnline: false);
      engine.llm.replies
        ..add(FakeLlm.callTool('web_search', const {}))
        ..add(_offline);
      final admission = await begin();
      final again = TestEngine(
        home: crashImage(home, 'image'),
        tools: [search],
        llm: FakeLlm(fallback: FakeLlm.say('Here is the plan.')),
        clock: ManualClock()..advance(const Duration(hours: 5)),
      );
      final end = await again.turnEnd(admission.id);
      expect(end.text, 'Here is the plan.');
      expect(search.calls, hasLength(1));
      expect(again.store.admissions.resumesOf(admission.id), 0);
    });
  });
}
