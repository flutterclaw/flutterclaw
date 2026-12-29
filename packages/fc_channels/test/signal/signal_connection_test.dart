import 'dart:async';

import 'package:fc_channels/src/adapter/channel_adapter.dart';
import 'package:fc_channels/src/adapter/channel_event.dart';
import 'package:fc_channels/src/signal/signal_adapter.dart';
import 'package:fc_channels/src/signal/signal_channel.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import '../telegram/fake_telegram.dart' show FakeLink, until;
import 'fake_signal.dart';

void main() {
  late FakeSignal server;
  late FakeLink link;

  setUp(() async {
    server = await FakeSignal.start();
    link = FakeLink();
  });
  tearDown(() => server.close());

  SignalAdapter open() => const SignalChannel().open(signalSetup(server.url));

  ({Future<void> done, CancelToken cancel}) start([SignalAdapter? adapter]) {
    final cancel = CancelToken();
    final done = (adapter ?? open()).run(link, cancel);
    done.ignore();
    addTearDown(() {
      cancel.cancel();
      return done.catchError((Object _) {});
    });
    return (done: done, cancel: cancel);
  }

  Future<List<MessageReceived>> receive(List<JsonMap> reports) async {
    reports.forEach(server.push);
    await open().sync(link, CancelToken());
    return link.events.cast<MessageReceived>();
  }

  Matcher problem({required bool needsOwner, String words = ''}) =>
      isA<ChannelProblem>()
          .having((p) => p.needsOwner, 'needsOwner', needsOwner)
          .having((p) => p.message, 'message', contains(words));

  group('asking for messages', () {
    test('keeps one request open and cancel ends it at once', () async {
      final run = start();
      await link.isConnected;
      await until(() => server.of('/v1/receive').isNotEmpty);
      server.push(incoming('one'));
      await link.stored(1);
      await until(() => server.of('/v1/receive').length == 3);
      // signal-cli would wait its whole time again after the first message, and
      // hold an answer back as long.
      expect(
        [
          for (final request in server.of('/v1/receive'))
            (request.query['timeout'], request.query['max_messages']),
        ],
        [('30', '1'), ('1', '50'), ('5', '1')],
      );
      final watch = Stopwatch()..start();
      run.cancel.cancel();
      await run.done;
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    });

    test('a request that is overdue after a sleep is asked again', () async {
      final clock = ManualClock();
      final adapter = const SignalChannel().open(
        signalSetup(server.url, clock: clock),
      );
      start(adapter);
      await until(() => server.of('/v1/receive').length == 1);
      adapter.checkConnection();
      await pumpEventQueue();
      expect(server.of('/v1/receive'), hasLength(1));

      clock.advance(const Duration(minutes: 12));
      adapter.checkConnection();

      await until(() => server.of('/v1/receive').length == 2);
    });

    test('many that wait are taken in batches', () async {
      final events = await receive([
        for (var i = 0; i < 120; i++) incoming('$i', timestamp: i + 1),
      ]);
      expect(events.map((e) => e.text), [for (var i = 0; i < 120; i++) '$i']);
      expect(server.of('/v1/receive'), hasLength(3));
    });

    test('waits shortly while the agent works, longer afterwards', () async {
      final clock = ManualClock();
      final adapter = const SignalChannel().open(
        signalSetup(server.url, clock: clock),
      );
      await adapter.showTyping(
        const DeliveryTarget(channel: 'signal', chatId: friendUuid),
        cancel: CancelToken(),
      );
      start(adapter);
      await until(() => server.of('/v1/receive').length == 1);
      clock.advance(const Duration(minutes: 3));
      server.push(envelope(extra: {'receiptMessage': <String, Object?>{}}));
      await until(() => server.of('/v1/receive').length == 3);
      expect(server.of('/v1/receive').map((r) => r.query['timeout']), [
        '5',
        '1',
        '30',
      ]);
    });

    test('a failure ends the run as a problem', () async {
      for (final (status, body, needsOwner) in [
        (400, {'error': 'User $ownNumber is not registered.'}, true),
        (400, {'error': 'Failed to read'}, false),
        (500, null, false),
        (200, {'unexpected': true}, false),
      ]) {
        server.answer('/v1/receive', status, body);
        await expectLater(
          open().run(link, CancelToken()),
          throwsA(problem(needsOwner: needsOwner)),
          reason: '$status $body',
        );
      }
      server.answer('/v1/receive', 0);
      await expectLater(
        open().run(link, CancelToken()),
        throwsA(problem(needsOwner: false, words: 'not reachable')),
      );
    });

    test('a message that cannot be stored ends the run with why', () async {
      link.onReceive = (_) async => throw StateError('disk full');
      server.push(incoming('x'));
      await expectLater(open().run(link, CancelToken()), throwsStateError);
    });
  });

  group('a live connection', () {
    setUp(() => server.mode = 'json-rpc');

    test('receives over a WebSocket and cancel closes it', () async {
      final run = start();
      await link.isConnected;
      await until(() => server.sockets.isNotEmpty);
      server
        ..push(incoming('one'))
        ..push({'error': 'a passing trouble'})
        ..push(incoming('two', timestamp: 2));
      await link.stored(2);
      expect(link.events.cast<MessageReceived>().map((e) => e.text), [
        'one',
        'two',
      ]);
      final watch = Stopwatch()..start();
      run.cancel.cancel();
      await run.done;
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
      await server.sockets.single.done;
    });

    test('a closed connection is a passing problem', () async {
      final run = start();
      await link.isConnected;
      await until(() => server.sockets.isNotEmpty);
      await server.sockets.single.close();
      await expectLater(run.done, throwsA(problem(needsOwner: false)));
    });

    test('an unknown account needs the owner', () async {
      final run = start();
      await link.isConnected;
      await until(() => server.sockets.isNotEmpty);
      server.push({'error': 'Specified account does not exist'});
      await expectLater(run.done, throwsA(problem(needsOwner: true)));
    });

    test('a message that cannot be stored ends the run with why', () async {
      link.onReceive = (_) async => throw StateError('disk full');
      final run = start();
      await link.isConnected;
      await until(() => server.sockets.isNotEmpty);
      server.push(incoming('x'));
      await expectLater(run.done, throwsStateError);
    });

    test('sync has nothing to fetch', () async {
      await open().sync(link, CancelToken());
      expect(server.of('/v1/receive'), isEmpty);
    });
  });
}
