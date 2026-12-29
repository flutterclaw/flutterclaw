import 'dart:async';

import 'package:fc_channels/src/adapter/channel_adapter.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import '../discord/support.dart';
import '../shared/secrets.dart';
import 'fake_slack.dart';

void main() {
  late FakeSlack slack;
  late RecordingLink link;
  late ChannelAdapter adapter;

  setUp(() async {
    slack = await startSlack();
    link = RecordingLink();
    adapter = slack.channel.open(
      setupWith({'bot_token': botToken, 'app_token': appToken}),
    );
  });

  Future<(Running, FakeSocket)> connect() async {
    final running = Running(adapter, link);
    final socket = await slack.socket();
    await link.onConnected;
    return (running, socket);
  }

  bool wasAcknowledged(FakeSocket socket, String envelope) =>
      socket.received.any((it) => it['envelope_id'] == envelope);

  test('connects with the app token and reports the bot', () async {
    await connect();

    expect(link.accounts.single.id, 'UBOT');
    expect(link.accounts.single.name, '@claw');
    expect(
      slack.api('auth.test').single.headers['authorization'],
      'Bearer $botToken',
    );
    expect(
      slack.api('apps.connections.open').single.headers['authorization'],
      'Bearer $appToken',
    );
  });

  test('acknowledges only what was stored, in any order', () async {
    final (_, socket) = await connect();
    final gate = Completer<void>();
    link.onReceive = (event) =>
        event.id.endsWith('1.000100') ? gate.future : Future.value();

    final slow = slack.deliver(socket, slackEvent());
    final fast = slack.deliver(socket, slackEvent(ts: '1700000002.000100'));

    await slack.acknowledged(socket, fast);
    expect(wasAcknowledged(socket, slow), isFalse);
    gate.complete();
    await slack.acknowledged(socket, slow);
  });

  test('a repeat of an event still being stored waits with it', () async {
    final (_, socket) = await connect();
    final gate = Completer<void>();
    link.onReceive = (_) => gate.future;

    final first = slack.deliver(socket, slackEvent());
    // Slack gave up waiting and sends it again.
    final again = slack.deliver(socket, slackEvent());
    final other = slack.deliver(socket, {'event': <String, Object?>{}});

    await slack.acknowledged(socket, other);
    expect(wasAcknowledged(socket, first), isFalse);
    expect(wasAcknowledged(socket, again), isFalse);
    expect(link.events, hasLength(1));
    gate.complete();
    await slack.acknowledged(socket, first);
    await slack.acknowledged(socket, again);
  });

  test('what was not stored is not acknowledged and ends the run', () async {
    final (running, socket) = await connect();
    link.onReceive = (_) => Future.error(StateError('disk full'));

    final envelope = slack.deliver(socket, slackEvent());

    await expectLater(running.done, throwsStateError);
    await socket.closed;
    expect(wasAcknowledged(socket, envelope), isFalse);
  });

  test('an envelope that cannot be read is skipped, not repeated', () async {
    final (running, socket) = await connect();

    // No date can hold this time.
    final broken = slack.deliver(socket, slackEvent(ts: 'Infinity'));
    final next = slack.deliver(socket, slackEvent());

    await slack.acknowledged(socket, broken);
    await slack.acknowledged(socket, next);
    expect(link.events, hasLength(1));
    expect(running.cancel.isCancelled, isFalse);
  });

  for (final reason in ['warning', 'refresh_requested']) {
    test('on $reason connects anew before leaving, losing nothing', () async {
      final (running, old) = await connect();
      slack.isGreeting = false;

      old.send({'type': 'disconnect', 'reason': reason});
      final next = await slack.socket();
      // Still the connection that works: the new one is not greeted yet.
      final last = slack.deliver(old, slackEvent());
      await slack.acknowledged(old, last);
      expect(old.isClosed, isFalse);
      slack.hello(next);
      await old.closed;
      final first = slack.deliver(next, slackEvent(ts: '1700000002.000100'));
      await slack.acknowledged(next, first);

      expect(link.events, hasLength(2));
      expect(running.cancel.isCancelled, isFalse);
      expect(slack.api('apps.connections.open'), hasLength(2));
    });
  }

  test('keeps going when Slack closes before the new one greets', () async {
    final (_, old) = await connect();
    slack.isGreeting = false;

    old.send({'type': 'disconnect', 'reason': 'refresh_requested'});
    final next = await slack.socket();
    await old.close();
    slack.hello(next);
    final envelope = slack.deliver(next, slackEvent());

    await slack.acknowledged(next, envelope);
  });

  test('a server that only ever asks to reconnect is not obeyed', () async {
    final (running, first) = await connect();
    var socket = first;
    for (var i = 0; i < 5; i++) {
      socket.send({'type': 'disconnect', 'reason': 'refresh_requested'});
      await socket.closed;
      socket = await slack.socket();
    }

    socket.send({'type': 'disconnect', 'reason': 'refresh_requested'});
    final envelope = slack.deliver(socket, slackEvent());
    await slack.acknowledged(socket, envelope);
    await socket.close();

    await expectLater(running.done, throwsA(problem(needsOwner: false)));
    expect(slack.sockets, hasLength(6));
  });

  for (final (reason, text, needsOwner, fault) in [
    ('link_disabled', 'Socket Mode is off', true, ChannelFault.socketModeOff),
    // Slack still counts connections that the phone lost.
    (
      'too_many_websockets',
      'Too many programs',
      false,
      ChannelFault.usedElsewhere,
    ),
  ]) {
    test('$reason ends the run', () async {
      final (running, socket) = await connect();

      socket.send({'type': 'disconnect', 'reason': reason});

      await expectLater(
        running.done,
        throwsA(
          problem(
            needsOwner: needsOwner,
            message: contains(text),
            fault: fault,
          ),
        ),
      );
    });
  }

  test('a lost connection is a passing problem', () async {
    final (running, socket) = await connect();

    await socket.close(1001);

    await expectLater(running.done, throwsA(problem(needsOwner: false)));
  });

  test('a check leaves a connection that answers alone', () async {
    final (running, socket) = await connect();

    final checking = (adapter as ChecksConnection).checkConnection();
    await pumpEventQueue();

    expect(socket.isClosed, isFalse);
    await running.stop();
    await checking.timeout(const Duration(seconds: 5));
  });

  test('cancelling completes and closes the socket', () async {
    final (running, socket) = await connect();

    running.cancel.cancel();
    await running.done.timeout(const Duration(seconds: 5));

    await socket.closed;
  });

  test('cancelling while waiting for the greeting is prompt', () async {
    slack.isGreeting = false;
    final running = Running(adapter, link);
    final socket = await slack.socket();
    final watch = Stopwatch()..start();

    running.cancel.cancel();
    await running.done;

    expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    await socket.closed;
  });

  test('connects anew when run again', () async {
    final (running, _) = await connect();
    await running.stop();

    Running(adapter, link);
    await slack.socket();
    await until(() => link.accounts.length == 2);
  });

  for (final (method, error, needsOwner) in [
    ('auth.test', 'invalid_auth', true),
    ('auth.test', 'account_inactive', true),
    ('apps.connections.open', 'not_allowed_token_type', true),
    ('apps.connections.open', 'internal_error', false),
  ]) {
    test('ok:false $error from $method', () async {
      slack.rest = (request) => request.path.endsWith(method)
          ? Answer({'ok': false, 'error': error})
          : null;

      await expectLater(
        adapter.run(link, CancelToken()),
        throwsA(problem(needsOwner: needsOwner)),
      );
      expect(slack.sockets, isEmpty);
    });
  }

  test('a rate limit on connecting says how long to wait', () async {
    slack.rest = (request) => request.path.endsWith('connections.open')
        ? const Answer(
            {'ok': false, 'error': 'ratelimited'},
            status: 429,
            headers: {'retry-after': '120'},
          )
        : null;

    await expectLater(
      adapter.run(link, CancelToken()),
      throwsA(
        isA<ChannelProblem>().having(
          (it) => it.retryAfter,
          'retryAfter',
          const Duration(minutes: 2),
        ),
      ),
    );
  });

  test('asks for both tokens', () async {
    final bare = slack.channel.open(setupWith({'bot_token': botToken}));

    await expectLater(
      bare.run(link, CancelToken()),
      throwsA(problem(needsOwner: true)),
    );
  });

  test('keeps tokens and tickets out of logs and problems', () async {
    const target = DeliveryTarget(channel: 'slack', chatId: 'C1');
    slack.rest = (_) => const Answer.drop();
    final broken = await complaintsOf(adapter, link, target);
    slack.rest = null;
    final (running, socket) = await connect();
    await socket.close(1001);
    final lost = await running.done.then<Object?>(
      (_) => null,
      onError: (Object error) => error,
    );
    await slack.server.close(force: true);
    final gone = await complaintsOf(adapter, link, target);

    expect('$broken $gone', contains('Connection refused'));
    expect('$broken $lost $gone', isNot(contains('secret-')));
  });
}
