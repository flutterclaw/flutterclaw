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

  /// The ids of the updates that the core has not stored yet.
  List<int> kept([FakeLink? of]) => [
    for (final update
        in tryDecodeJsonObject((of ?? link).memory['updates.999'])
                ?.objects('updates') ??
            const <JsonMap>[])
      ?update.integer('update_id'),
  ];

  group('offset', () {
    test('nothing waits until an event is stored', () async {
      server.push(message(10, text: 'Look at this film'));
      final downloading = Completer<void>();
      link.onReceive = (event) =>
          event.id == '7:10' ? downloading.future : Future.value();
      final run = start();
      await until(() => kept().isNotEmpty);
      server.push(message(11, text: '/stop'));
      await link.stored(1);
      expect((link.events.single as MessageReceived).text, '/stop');
      // Telegram has forgotten both, and the phone only what is stored.
      await until(() => server.queue.isEmpty);
      await until(() => kept().length == 1);
      expect(kept(), [10]);
      expect(storedOffset(), 12);

      downloading.complete();
      await link.stored(2);
      await until(() => kept().isEmpty);
      // Not a hot loop: one long poll is held.
      final asked = server.of('getUpdates').length;
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(server.of('getUpdates'), hasLength(asked));
      expect(server.of('getUpdates').last.params['timeout'], 50);
      run.cancel.cancel();
      await run.done;
    });

    test('an update is on disk before Telegram may forget it', () async {
      server.push(message(10, text: 'a'));
      link.onReceive = (_) => Completer<void>().future;
      start();
      await until(() => server.queue.isEmpty);
      expect(kept(), [10]);
    });

    test('what was not stored when the process ended comes back', () async {
      server
        ..push(message(10, text: 'a'))
        ..push(message(11, text: 'b'));
      link.onReceive = (event) =>
          event.id == '7:10' ? Completer<void>().future : Future.value();
      start();
      await until(() => server.queue.isEmpty);
      final restarted = FakeLink(memory: {...link.memory});
      start(restarted);
      await restarted.stored(2);
      expect(restarted.events.map((event) => event.id), ['7:10', '7:11']);
      await until(() => kept(restarted).isEmpty);
    });

    test('a kept update that nothing can read is left out', () async {
      link.memory['updates.999'] = '{"updates": [7, {"update_id": "x"}]}';
      server.push(message(1, text: 'a'));
      start();
      await link.stored(1);
      await until(() => kept().isEmpty);
    });

    test('too many that wait hold up the rest', () async {
      final release = Completer<void>();
      link.onReceive = (_) => release.future;
      for (var id = 1; id <= 300; id++) {
        server.push(message(id, text: '$id'));
      }
      start();
      await until(() => server.queue.isEmpty || kept().length == 300);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      final asked = server.of('getUpdates').length;
      server.push(message(301, text: 'last'));
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(server.of('getUpdates'), hasLength(asked));
      release.complete();
      await link.stored(301);
    });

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
      release.complete();
      await link.stored(3);
    });

    test('what could not be stored ends the connection and stays', () async {
      link.onReceive = (event) async {
        if (event.id == '7:2') throw StateError('disk full');
      };
      server
        ..push(message(1, text: 'a'))
        ..push(message(2, text: 'b'))
        ..push(message(3, text: 'c'));
      final first = start();
      await expectLater(first.done, throwsStateError);
      expect(kept(), [2]);

      final restarted = FakeLink(memory: {...link.memory});
      start(restarted);
      await restarted.stored(1);
      expect(restarted.events.map((e) => e.id), ['7:2']);
      await until(() => kept(restarted).isEmpty);
    });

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
        'edited_message',
        'callback_query',
        'message_reaction',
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
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
      expect(link.accounts.single.name, '@claw_bot');
    });

    test('a request that is overdue after a sleep is asked again', () async {
      final clock = ManualClock();
      final adapter = adapterFor(server, clock: clock);
      final cancel = CancelToken();
      final done = adapter.run(link, cancel);
      await until(() => server.of('getUpdates').length == 2);
      final checks = adapter as ChecksConnection;
      await checks.checkConnection();
      expect(server.of('getUpdates'), hasLength(2));

      clock.advance(const Duration(minutes: 12));
      await checks.checkConnection();

      // One that is answered at once, and then the long one.
      await until(() => server.of('getUpdates').length == 4);
      expect(link.accounts, hasLength(1), reason: 'nothing connects anew');
      cancel.cancel();
      await done;
    });

    for (final (answer, needsOwner, words, fault) in [
      (
        Answer.error(401, 'Unauthorized'),
        true,
        'token',
        ChannelFault.tokenRejected,
      ),
      (
        Answer.error(404, 'Not Found'),
        true,
        'token',
        ChannelFault.tokenRejected,
      ),
      (
        Answer.error(
          409,
          "Conflict: can't use getUpdates method while webhook is active",
        ),
        true,
        'webhook',
        ChannelFault.webhookSet,
      ),
      (
        Answer.error(429, 'Too Many Requests', retryAfter: 17),
        false,
        'wait',
        ChannelFault.rateLimited,
      ),
      (const Answer(502, null), false, '502', ChannelFault.other),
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
              .having((p) => p.fault, 'fault', fault)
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
      expect(last.fault, ChannelFault.usedElsewhere);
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
      expect(kept(), isEmpty);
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
          isA<ChannelProblem>().having(
            (p) => p.fault,
            'fault',
            ChannelFault.webhookSet,
          ),
        ),
      );
    });
  });
}
