import 'dart:async';

import 'support/engine.dart';

/// A chat of version 1 on Discord that turns out to be a thread on a server.
const _before = ChatPlace(
  agentId: 'default',
  channel: 'discord',
  type: 'direct',
  chatId: '77',
);
const _after = ChatPlace(
  agentId: 'default',
  channel: 'discord',
  type: 'group',
  chatId: '99',
  threadId: '77',
);

const _inGroup = Principal(id: 'discord:7', surface: Surface.group);

void main() {
  late TestEngine engine;
  setUp(() => engine = TestEngine());

  Future<SessionRecord> begin(ChatPlace place, {String? key}) =>
      engine.newSession(
        source: place.channel,
        key: key ?? place.key,
        chatId: place.chatId,
        chatType: place.type,
      );

  Future<void> move() => engine.sessions.moveChat(_before, to: _after);

  test(
    'a conversation goes on where the messages of its chat belong',
    () async {
      engine.sources.memory = 'The user has a secret.';
      final old = await begin(_before);
      await engine.ask(old.id, 'One');
      final reset = await engine.sessions.mutate(
        SessionMutation(
          sessionId: old.id,
          requestId: 'reset',
          change: const ResetSession(),
        ),
        by: Principal.owner,
      );
      final live = reset.targetSessionId!;
      await engine.ask(live, 'Two');
      String prompt() => engine.store.sessions.frame(live).system!.context;
      expect(prompt(), contains('The user has a secret.'));
      await move();

      expect(engine.sessions.findByKey(_before.key), isNull);
      expect(_after.key, 'agent:default:discord:group:99:thread:77');
      for (final id in [old.id, live]) {
        final session = engine.sessions.find(id)!;
        expect(
          (session.key, session.chatType, session.chatId, session.threadId),
          (_after.key, 'group', '99', '77'),
        );
      }
      expect(engine.sessions.findByKey(_after.key)!.id, live);
      // What the user allowed there was not meant for everybody here.
      expect(engine.toolBox.forgotten, contains(live));

      await engine.ask(live, 'Three', by: _inGroup);
      expect(engine.transcript(live).first, 'user: Two');
      expect(
        prompt(),
        isNot(contains('The user has a secret.')),
        reason: 'others read along now',
      );
    },
  );

  test('of two conversations the one that was used last goes on', () async {
    for (final isOldLater in [false, true]) {
      engine = TestEngine();
      final old = await begin(_before);
      final now = await begin(_after);
      for (final id in isOldLater ? [now.id, old.id] : [old.id, now.id]) {
        engine.clock.advance(const Duration(minutes: 1));
        await engine.ask(id, 'Hello');
      }
      await move();
      final (next, ended) = isOldLater ? (old.id, now.id) : (now.id, old.id);
      expect(engine.sessions.findByKey(_after.key)!.id, next);
      final before = engine.sessions.find(ended)!;
      expect((before.key, before.endReason), (_after.key, 'reset'));
      expect(before.endedAt, before.lastActivityAt);
      expect(engine.sessions.resolve(ended), next);
      expect(engine.transcript(ended), hasLength(2));
    }
  });

  test('one that has something left to answer goes on', () async {
    final old = await begin(_before);
    final now = await begin(_after);
    engine.llm.fallback = FakeLlm.hang();
    final waiting = await engine.submit(now.id, 'One', by: _inGroup);
    engine.clock.advance(const Duration(minutes: 1));
    engine.store.sessions.update(old.id, {
      'last_activity_at': engine.clock.now().epochSeconds,
    });
    await move();
    expect(engine.sessions.findByKey(_after.key)!.id, now.id);
    expect(engine.sessions.resolve(old.id), now.id);
    await engine.prompts.interrupt(now.id);
    expect((await engine.turnEnd(waiting.id)).sessionId, now.id);
  });

  test('nothing that waits gets lost', () async {
    final old = await begin(_before);
    final now = await begin(_after);
    engine.llm.fallback = FakeLlm.hang();
    final first = await engine.submit(now.id, 'One', by: _inGroup);
    final second = await engine.submit(now.id, 'Two', by: _inGroup);
    await engine.until(() => engine.count<TurnStarted>() == 1);
    engine.clock.advance(const Duration(minutes: 1));
    await engine.submit(old.id, 'Three');
    await engine.until(() => engine.count<TurnStarted>() == 2);
    final fourth = await engine.submit(old.id, 'Four');
    await move();

    // Both are at work, so the one that was used last goes on.
    expect(engine.sessions.findByKey(_after.key)!.id, old.id);
    engine.llm.fallback = FakeLlm.say('ok');
    await engine.prompts.interrupt(now.id);
    await engine.prompts.interrupt(old.id, holdQueue: false);
    expect((await engine.turnEnd(first.id)).sessionId, now.id);
    for (final waiting in [second, fourth]) {
      final end = await engine.turnEnd(waiting.id);
      expect((end.sessionId, end.status), (old.id, TurnStatus.complete));
    }
  });

  test('without a conversation there nothing happens, however often', () async {
    final other = await begin(_after);
    await engine.ask(other.id, 'Hello');
    final revision = engine.sessions.find(other.id)!.revision;
    await move();
    await move();
    expect(engine.sessions.find(other.id)!.revision, revision);
    expect(engine.count<CatalogChanged>(), 0);
  });

  test('lists hear about it', () async {
    await begin(_before);
    await move();
    final change = engine.events.whereType<CatalogChanged>().single;
    expect((change.catalog, change.agentId), (Catalog.sessions, 'default'));
  });

  test('copies move along without a key, and no other chat does', () async {
    await begin(_before);
    final copy = await engine.newSession(
      source: 'discord',
      chatId: '77',
      chatType: 'direct',
    );
    final other = await begin(
      const ChatPlace(
        agentId: 'default',
        channel: 'discord',
        type: 'direct',
        chatId: '8',
      ),
    );
    await move();
    final moved = engine.sessions.find(copy.id)!;
    expect((moved.key, moved.chatId, moved.chatType), (null, '99', 'group'));
    expect(engine.sessions.find(other.id)!.key, endsWith(':direct:8'));
  });
}
