import 'dart:async';
import 'dart:convert';

import 'package:fc_channels/src/adapter/channel_adapter.dart';
import 'package:fc_channels/src/adapter/channel_event.dart';
import 'package:fc_channels/src/telegram/telegram_channel.dart';
import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import 'fake_telegram.dart';

void main() {
  late FakeTelegram server;
  late FakeLink link;

  setUp(() async {
    server = await FakeTelegram.start();
    link = FakeLink();
  });
  tearDown(() => server.close());

  /// Runs an adapter until the test ends.
  ({Future<void> done, CancelToken cancel}) start([FakeLink? to]) {
    final cancel = CancelToken();
    final done = adapterFor(server).run(to ?? link, cancel);
    done.ignore();
    addTearDown(() {
      cancel.cancel();
      return done.catchError((Object _) {});
    });
    return (done: done, cancel: cancel);
  }

  int? storedOffset([FakeLink? of]) =>
      int.tryParse((of ?? link).memory['offset.999']?.split(':').first ?? '');

  group('offset', () {
    test(
      'a command is handed over once, however long the answer takes',
      () async {
        server.push(message(10, text: '/new'));
        final answering = Completer<void>();
        link.onReceive = (_) => answering.future;
        start();
        await until(() => server.of('getUpdates').isNotEmpty);
        await Future<void>.delayed(const Duration(milliseconds: 40));
        // Nothing is asked again while the event is not stored.
        expect(server.of('getUpdates'), hasLength(1));
        expect(storedOffset(), isNull);

        answering.complete();
        await link.stored(1);
        await until(() => server.of('getUpdates').length >= 2);
        await Future<void>.delayed(const Duration(milliseconds: 40));
        expect(link.events, hasLength(1));
        expect(storedOffset(), 11);
        // Confirming and then holding one long poll, not a hot loop.
        expect(server.of('getUpdates'), hasLength(2));
        expect(server.of('getUpdates').last.params['offset'], 11);
        expect(server.of('getUpdates').last.params['timeout'], 50);
      },
    );

    test('updates that hold nothing for the agent are confirmed too', () async {
      server
        ..push({'update_id': 1, 'edited_message': <String, Object?>{}})
        ..push(message(2, extra: {'new_chat_title': 'x'}))
        ..push({'update_id': 3, 'some_future_thing': 1});
      start();
      await link.isConnected;
      await until(() => server.of('getUpdates').length >= 2);
      expect(link.events, isEmpty);
      expect(storedOffset(), 4);
      expect(server.queue, isEmpty);
    });

    test('an update that cannot be read stops nothing', () async {
      server
        ..push(message(1, text: 'a'))
        ..push(message(2, text: 'b', extra: {'date': 9000000000000}))
        ..push(message(3, text: 'c'));
      start();
      await link.stored(2);
      expect(link.events.map((event) => event.id), ['7:1', '7:3']);
      await until(() => storedOffset() == 4);
    });

    test('a batch is handed over without waiting and in order', () async {
      final release = Completer<void>();
      final seen = <String>[];
      link.onReceive = (event) {
        seen.add(event.id);
        return release.future;
      };
      server
        ..push(message(1, text: 'a'))
        ..push(message(2, text: 'b'))
        ..push(message(3, text: 'c'));
      start();
      await until(() => seen.length == 3);
      expect(seen, ['7:1', '7:2', '7:3']);
      expect(storedOffset(), isNull);
      release.complete();
      await link.stored(3);
    });

    test(
      'restarting in the middle of a batch loses and repeats nothing',
      () async {
        link.onReceive = (event) async {
          if (event.id == '7:2') throw StateError('disk full');
        };
        server
          ..push(message(1, text: 'a'))
          ..push(message(2, text: 'b'))
          ..push(message(3, text: 'c'));
        final first = start();
        await expectLater(first.done, throwsStateError);
        expect(storedOffset(), 2);

        final restarted = FakeLink(memory: {...link.memory});
        start(restarted);
        await restarted.stored(2);
        // The first is not fetched again; the third is, and has the id the core
        // saw before, which makes it one message.
        expect(restarted.events.map((e) => e.id), ['7:2', '7:3']);
        await until(() => storedOffset(restarted) == 4);
      },
    );

    test('an offset from long ago is not used', () async {
      final old = DateTime.now().subtract(const Duration(days: 8));
      link.memory['offset.999'] = '500:${old.millisecondsSinceEpoch ~/ 1000}';
      server.push(message(3, text: 'ids start anew after a quiet week'));
      start();
      await link.stored(1);
      expect(server.of('getUpdates').first.params, isNot(contains('offset')));
    });

    test('allowed_updates is a JSON array', () async {
      start();
      await link.isConnected;
      final sent = jsonDecode(utf8.decode(server.of('getUpdates').first.body));
      expect((sent as Map<String, Object?>)['allowed_updates'], [
        'message',
        'callback_query',
        'stopped_message_generation',
      ]);
    });
  });

  group('connection', () {
    test('cancelling ends the long poll at once', () async {
      final run = start();
      await until(() => server.of('getUpdates').length == 2);
      final watch = Stopwatch()..start();
      run.cancel.cancel();
      await run.done;
      expect(watch.elapsedMilliseconds, lessThan(500));
      expect(link.accounts.single.name, '@claw_bot');
    });

    for (final (answer, needsOwner, words) in [
      (Answer.error(401, 'Unauthorized'), true, 'token'),
      (Answer.error(404, 'Not Found'), true, 'token'),
      (
        Answer.error(
          409,
          "Conflict: can't use getUpdates method while webhook is active",
        ),
        true,
        'webhook',
      ),
      (Answer.error(429, 'Too Many Requests', retryAfter: 17), false, 'wait'),
      (const Answer(502, null), false, '502'),
    ]) {
      test('getUpdates answered ${answer.status} $words', () async {
        server.answer('getUpdates', answer);
        final problem = await adapterFor(server)
            .run(link, CancelToken())
            .then<Object?>((_) => null, onError: (Object e) => e);
        expect(
          problem,
          isA<ChannelProblem>()
              .having((p) => p.needsOwner, 'needsOwner', needsOwner)
              .having((p) => p.message, 'message', contains(words))
              .having(
                (p) => p.retryAfter,
                'retryAfter',
                answer.status == 429 ? const Duration(seconds: 17) : null,
              ),
        );
        expect(server.of('getUpdates'), hasLength(1));
      });
    }

    test('another program is a problem once it keeps asking', () async {
      final adapter = adapterFor(server);
      final conflict = Answer.error(
        409,
        'Conflict: terminated by other getUpdates request; make sure that only '
        'one bot instance is running',
      );
      Future<ChannelProblem> refused() async {
        // The first request does not wait, so it is hardly ever the one.
        server
          ..answer('getUpdates', Answer.ok(const <Object?>[]))
          ..answer('getUpdates', conflict);
        return await adapter
                .run(link, CancelToken())
                .then<Object?>((_) => null, onError: (Object e) => e)
            as ChannelProblem;
      }

      for (var i = 0; i < 2; i++) {
        final passing = await refused();
        expect(passing.needsOwner, isFalse);
        expect(passing.retryAfter, isNotNull);
      }
      // A long poll that was not disturbed starts the count again.
      server
        ..answer('getUpdates', Answer.ok(const <Object?>[]))
        ..answer('getUpdates', Answer.ok([message(1, text: 'x')]));
      final cancel = CancelToken();
      final run = adapter.run(link, cancel);
      await link.stored(1);
      await until(() => link.memory.containsKey('offset.999'));
      cancel.cancel();
      await run;

      expect((await refused()).needsOwner, isFalse);
      expect((await refused()).needsOwner, isFalse);
      final last = await refused();
      expect(last.needsOwner, isTrue);
      expect(last.message, contains('Another program'));
    });

    test('no problem ever holds the token', () async {
      server.answer('getMe', Answer.error(400, 'bad bot$token/getMe'));
      final echoed = await adapterFor(server)
          .run(link, CancelToken())
          .then<Object?>((_) => null, onError: (Object e) => e);
      expect('$echoed', isNot(contains('AAHfake')));

      final gone = adapterFor(server);
      await server.close();
      final refused = await gone
          .run(link, CancelToken())
          .then<Object?>((_) => null, onError: (Object e) => e);
      expect(refused, isA<ChannelProblem>());
      expect('$refused', isNot(contains('AAHfake')));
      server = await FakeTelegram.start();
    });

    test('a token that would change the address is never sent', () async {
      final adapter = TelegramChannel(baseUrl: server.url)
          .open(setupFor('1:a/../../x?y'));
      await expectLater(
        adapter.run(link, CancelToken()),
        throwsA(
          isA<ChannelProblem>().having((p) => p.needsOwner, 'needsOwner', true),
        ),
      );
      expect(server.calls, isEmpty);
    });

    test(
      'the menu gets underscores and commands come back with their name',
      () async {
        server.push(message(1, text: '/daily_brief now'));
        start();
        await link.stored(1);
        final menu = server
            .of('setMyCommands')
            .single
            .params
            .objects('commands');
        expect(menu.map((c) => c['command']), ['new', 'daily_brief']);
        expect(
          (link.events.single as MessageReceived).text,
          '/daily-brief now',
        );
      },
    );

    test('the menu is set again only when it changes', () async {
      final first = start();
      await link.isConnected;
      first.cancel.cancel();
      await first.done;
      final again = FakeLink(memory: {...link.memory});
      start(again);
      await again.isConnected;
      expect(server.of('setMyCommands'), hasLength(1));
    });

    test('sync fetches what waits, confirms it and returns', () async {
      server.push(message(5, text: 'while away'));
      await adapterFor(server).sync(link, CancelToken());
      expect(link.events, hasLength(1));
      expect(server.queue, isEmpty);
      expect(
        server.of('getUpdates').map((c) => c.params['timeout']),
        everyElement(0),
      );
    });

    test('sync leaves a running connection alone', () async {
      final adapter = adapterFor(server);
      final cancel = CancelToken();
      final done = adapter.run(link, cancel);
      await link.isConnected;
      await until(() => server.of('getUpdates').length == 2);
      await adapter.sync(link, CancelToken());
      expect(server.of('getUpdates'), hasLength(2));
      cancel.cancel();
      await done;
    });

    test('verify reports a webhook that would swallow the messages', () async {
      server.answer(
        'getWebhookInfo',
        Answer.ok({'url': 'https://x.test/hook'}),
      );
      await expectLater(
        TelegramChannel(baseUrl: server.url)
            .verify(setupFor(token), CancelToken()),
        throwsA(
          isA<ChannelProblem>().having((p) => p.needsOwner, 'needsOwner', true),
        ),
      );
    });
  });
}
