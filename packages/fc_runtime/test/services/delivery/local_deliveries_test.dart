import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/services/delivery/local_deliveries.dart';
import 'package:test/test.dart';

import '../support/fixture.dart';

void main() {
  late Fixture f;
  late _Hub hub;
  setUp(() {
    f = Fixture.create();
    hub = _Hub();
    f.kernel.channels = hub;
  });

  OutgoingMessage message(String text, {String chat = '1', String? channel}) =>
      OutgoingMessage(
        target: DeliveryTarget(channel: channel ?? 'telegram', chatId: chat),
        text: text,
      );

  Future<Delivery> send(String text, {String chat = '1', String? channel}) =>
      f.deliveries.enqueue(message(text, chat: chat, channel: channel));

  Delivery? stored(Delivery delivery) =>
      f.kernel.store.deliveries.find(delivery.id);

  Future<void> pass(Duration time) async {
    f.clock.advance(time);
    f.host.wakes.wake();
    await f.settle();
  }

  test('sends and keeps the ids of the channel', () async {
    f.deliveries.start();
    final delivery = await send('Hello');
    await f.settle();
    expect(hub.sent, ['Hello']);
    expect(stored(delivery)!.status, DeliveryStatus.sent);
    expect(stored(delivery)!.externalIds, ['m1']);
    expect(f.deliveries.open, isEmpty);
    expect(f.host.leases.held, isEmpty);
  });

  test('one message at a time per chat, in order; chats in parallel', () async {
    f.deliveries.start();
    hub.isHolding = true;
    await send('a1');
    await send('a2');
    await send('b1', chat: '2');
    await f.settle();
    expect(hub.sent, ['a1', 'b1']);
    hub.release(const SendSucceeded(['x']));
    await f.settle();
    expect(hub.sent, ['a1', 'b1', 'a2']);
    hub.release(const SendSucceeded(['x']));
  });

  test('a message inside a transaction goes out after flush', () async {
    f.deliveries.start();
    await f.settle();
    f.kernel.store.transaction(() => f.deliveries.enqueueNow(message('Hi')));
    await f.settle();
    expect(hub.sent, isEmpty);
    f.deliveries.flush();
    await f.settle();
    expect(hub.sent, ['Hi']);
  });

  test('a full disk delays messages and does not end the app', () async {
    final errors = <Object>[];
    await runZonedGuarded(() async {
      f.deliveries.start();
      f.kernel.store.execute(
        'CREATE TEMP TRIGGER full BEFORE UPDATE ON deliveries '
        "BEGIN SELECT RAISE(ABORT, 'database or disk is full'); END",
      );
      final delivery = await send('Hello');
      await f.settle();
      expect(hub.sent, isEmpty);
      f.kernel.store.execute('DROP TRIGGER full');
      f.deliveries.flush();
      await f.settle();
      expect(stored(delivery)!.status, DeliveryStatus.sent);
    }, (error, stack) => errors.add(error));
    expect(errors, isEmpty);
  });

  test('takes a future of any one outcome', () async {
    f.deliveries.start();
    hub.isNarrow = true;
    final delivery = await send('Hello');
    await f.settle();
    expect(stored(delivery)!.status, DeliveryStatus.sent);
  });

  test('three attempts, after 30 and 120 seconds', () async {
    f.deliveries.start();
    hub.outcome = const SendDeferred('Server error');
    final delivery = await send('Hello');
    await f.settle();
    expect(stored(delivery)!.attempts, 1);
    await pass(const Duration(seconds: 29));
    expect(hub.sent, hasLength(1));
    await pass(const Duration(seconds: 1));
    expect(hub.sent, hasLength(2));
    await pass(const Duration(seconds: 119));
    expect(hub.sent, hasLength(2));
    await pass(const Duration(seconds: 1));
    expect(hub.sent, hasLength(3));
    expect(stored(delivery)!.status, DeliveryStatus.failed);
    expect(stored(delivery)!.error, 'Server error');
    expect(f.host.notifier.visible.values.single.kind, NoticeKind.failure);
    await pass(const Duration(days: 1));
    expect(hub.sent, hasLength(3));
  });

  test('a rate limit costs no attempt and is capped at 15 minutes', () async {
    f.deliveries.start();
    hub.outcome = const SendDeferred('Slow', retryAfter: Duration(hours: 9));
    final delivery = await send('Hello');
    await f.settle();
    expect(stored(delivery)!.attempts, 0);
    hub.outcome = null;
    await pass(const Duration(minutes: 14));
    expect(hub.sent, hasLength(1));
    await pass(const Duration(minutes: 1));
    expect(stored(delivery)!.status, DeliveryStatus.sent);
  });

  test('a later message does not overtake one that waits', () async {
    f.deliveries.start();
    hub.outcome = const SendDeferred('Server error');
    await send('first');
    await f.settle();
    hub.outcome = null;
    await send('second');
    await f.settle();
    expect(hub.sent, ['first']);
    await pass(const Duration(seconds: 30));
    expect(hub.sent, ['first', 'first', 'second']);
  });

  test('a refusal is final and does not hold back the next', () async {
    f.deliveries.start();
    hub.outcome = const SendRefused('Blocked by the user');
    final delivery = await send('Hello');
    await f.settle();
    hub.outcome = null;
    await send('Next', chat: '1');
    await f.settle();
    expect(stored(delivery)!.status, DeliveryStatus.failed);
    expect(hub.sent, ['Hello', 'Next']);
  });

  group('unknown', () {
    test('is never sent again by itself', () async {
      f.deliveries.start();
      hub.outcome = const SendUncertain('No answer');
      final delivery = await send('Hello');
      await f.settle();
      expect(stored(delivery)!.status, DeliveryStatus.unknown);
      hub.outcome = null;
      await pass(const Duration(hours: 5));
      expect(hub.sent, hasLength(1));
      expect(f.deliveries.open, hasLength(1));

      await f.deliveries.retry(delivery.id);
      await f.settle();
      expect(hub.sent, hasLength(2));
      expect(stored(delivery)!.status, DeliveryStatus.sent);
      expect(f.host.notifier.visible, isEmpty);
    });

    test('is what closing the app while sending leaves', () async {
      f.deliveries.start();
      hub.isHolding = true;
      final delivery = await send('Hello');
      await f.settle();
      expect(stored(delivery)!.status, DeliveryStatus.sending);
      hub.release(const SendUncertain('Cut off'));
      await f.restart();
      f.kernel.channels = hub..isHolding = false;
      f.deliveries.start();
      await f.settle();
      expect(stored(delivery)!.status, DeliveryStatus.unknown);
      expect(hub.sent, hasLength(1));
    });

    test('rows left in "sending" become unknown at the start', () async {
      final delivery = await send('Hello');
      f.kernel.store.deliveries.markSending(delivery.id, now: f.clock.now());
      f.deliveries.start();
      await f.settle();
      expect(stored(delivery)!.status, DeliveryStatus.unknown);
      expect(hub.sent, isEmpty);
    });

    test('is the result when the channel throws', () async {
      f.deliveries.start();
      hub.error = Exception('boom');
      final delivery = await send('Hello');
      await f.settle();
      expect(stored(delivery)!.status, DeliveryStatus.unknown);
      expect(f.host.leases.held, isEmpty);
    });
  });

  group('an offline channel', () {
    test('waits without a timer and starts when it is back', () async {
      final timers = <Duration>[];
      await runZoned(
        () async {
          f.deliveries.start();
          hub.setOnline('telegram', isOnline: false);
          final delivery = await send('Hello');
          await f.settle();
          expect(hub.sent, isEmpty);
          expect(stored(delivery)!.attempts, 0);
          expect(timers, isEmpty);
          hub.setOnline('telegram', isOnline: true);
          await f.settle();
          expect(hub.sent, ['Hello']);
        },
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, body) {
            if (duration > Duration.zero) timers.add(duration);
            return parent.createTimer(zone, duration, body);
          },
        ),
      );
    });

    test('does not hold back other channels, however long its queue', () async {
      f.deliveries.start();
      hub.setOnline('telegram', isOnline: false);
      for (var i = 0; i < 30; i++) {
        await send('t$i', chat: '$i');
      }
      await send('discord', channel: 'discord');
      await f.settle();
      expect(hub.sent, ['discord']);
    });

    test('gives up after a day', () async {
      f.deliveries.start();
      hub.setOnline('telegram', isOnline: false);
      final delivery = await send('Hello');
      await pass(const Duration(hours: 24));
      expect(stored(delivery)!.status, DeliveryStatus.failed);
      hub.setOnline('telegram', isOnline: true);
      await f.settle();
      expect(hub.sent, isEmpty);
    });

    test('that goes down while sending costs no attempt', () async {
      f.deliveries.start();
      hub.isHolding = true;
      final delivery = await send('Hello');
      await f.settle();
      hub.setOnline('telegram', isOnline: false);
      hub.release(const SendDeferred('Connection lost'));
      await f.settle();
      expect(stored(delivery)!.status, DeliveryStatus.pending);
      expect(stored(delivery)!.attempts, 0);
    });
  });

  group('a channel that hangs', () {
    test('is given up on, and the message is not sent again', () async {
      final deliveries = LocalDeliveries(
        f.kernel,
        sendTimeout: const Duration(milliseconds: 40),
      )..start();
      addTearDown(deliveries.stop);
      hub.isHolding = true;
      final delivery = await deliveries.enqueue(message('Hello'));
      await deliveries.enqueue(message('Next'));
      await f.settle();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await f.settle();
      expect(hub.cancels.first.isCancelled, isTrue);
      expect(stored(delivery)!.status, DeliveryStatus.unknown);
      expect(hub.sent, ['Hello', 'Next']);
    });

    test('does not take every place from the other channels', () async {
      f.deliveries.start();
      hub.isHolding = true;
      for (var i = 0; i < 6; i++) {
        await send('t$i', chat: '$i');
      }
      await send('discord', channel: 'discord');
      await f.settle();
      expect(hub.sent, ['t0', 't1', 'discord']);
    });
  });

  test('a message cut off by the end of the process is reported', () async {
    f.deliveries.start();
    hub.isHolding = true;
    final delivery = await send('Hello');
    await f.settle();
    // The process dies, so nothing is settled, and another one starts.
    final next = LocalDeliveries(f.kernel)..start();
    addTearDown(next.stop);
    await f.settle();
    expect(stored(delivery)!.status, DeliveryStatus.unknown);
    expect(f.host.notifier.visible.values.single.kind, NoticeKind.failure);
    expect(hub.sent, hasLength(1));
  });

  test('channels may come after the start', () async {
    f.kernel.channels = null;
    f.deliveries.start();
    await send('Hello');
    await f.settle();
    f.kernel.channels = hub;
    f.deliveries.flush();
    await f.settle();
    expect(hub.sent, ['Hello']);
  });

  test('discarding stops a message on its way', () async {
    f.deliveries.start();
    hub.isHolding = true;
    final delivery = await send('Hello');
    await f.settle();
    await f.deliveries.discard(delivery.id);
    expect(hub.cancels.single.isCancelled, isTrue);
    hub.release(const SendUncertain('Cancelled'));
    await f.settle();
    expect(stored(delivery), isNull);
    expect(f.host.notifier.visible, isEmpty);
  });

  test('an empty message is refused', () {
    expect(() => send('  '), refusedWith(RefusalReason.invalidParams));
  });
}

final class _Hub implements ChannelHub {
  final List<String> sent = [];
  final List<CancelToken> cancels = [];
  final Set<String> _offline = {};
  final StreamController<void> _changes = StreamController.broadcast();
  final List<Completer<SendOutcome>> _held = [];

  /// Null succeeds.
  SendOutcome? outcome;
  Exception? error;
  bool isHolding = false;

  /// Answers with a future of the one outcome it can have, as a channel with
  /// nothing to get wrong does.
  bool isNarrow = false;

  void setOnline(String channel, {required bool isOnline}) {
    isOnline ? _offline.remove(channel) : _offline.add(channel);
    _changes.add(null);
  }

  /// Ends what is being held.
  void release(SendOutcome outcome) {
    for (final completer in [..._held]) {
      completer.complete(outcome);
    }
    _held.clear();
  }

  @override
  Stream<void> get changes => _changes.stream;

  @override
  List<ChannelView> get channels => const [];

  @override
  bool canSend(String channel) => !_offline.contains(channel);

  @override
  Future<SendOutcome> send(OutgoingMessage message, {CancelToken? cancel}) {
    sent.add(message.text);
    cancels.add(cancel!);
    if (error case final error?) return Future.error(error);
    if (isHolding) {
      final completer = Completer<SendOutcome>();
      _held.add(completer);
      return completer.future;
    }
    if (isNarrow) {
      return Future<SendSucceeded>.value(const SendSucceeded(['m']));
    }
    return Future.value(outcome ?? SendSucceeded(['m${sent.length}']));
  }

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
