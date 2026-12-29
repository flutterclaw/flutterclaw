import 'package:fc_channels/src/adapter/channel_adapter.dart';
import 'package:fc_channels/src/adapter/channel_event.dart';
import 'package:fc_channels/src/whatsapp/whatsapp_channel.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_whatsapp/fc_whatsapp.dart';
import 'package:fc_whatsapp/testing.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  Matcher problem(ChannelFault fault, {required bool needsOwner}) => throwsA(
    isA<ChannelProblem>()
        .having((it) => it.fault, 'fault', fault)
        .having((it) => it.needsOwner, 'needsOwner', needsOwner),
  );

  test('says who is connected', () async {
    final whatsApp = await Connected.open({});
    expect(whatsApp.link.accounts.single.id, ownNumber);
    expect(whatsApp.link.accounts.single.name, '+$ownNumber');
  });

  test('leaves nothing behind when it is stopped', () async {
    final whatsApp = await Connected.open({});
    whatsApp.stop();
    await whatsApp.run;
    expect(whatsApp.client.isRunning, isFalse);
  });

  for (final (end, fault, needsOwner) in [
    (WaEnd.lost, ChannelFault.unreachable, false),
    (WaEnd.signedOut, ChannelFault.linkEnded, true),
    (WaEnd.blocked, ChannelFault.accountBlocked, true),
    (WaEnd.outdated, ChannelFault.appOutdated, true),
    (WaEnd.replaced, ChannelFault.usedElsewhere, false),
    (WaEnd.slowDown, ChannelFault.rateLimited, false),
  ]) {
    test('says what ${end.name} means', () async {
      final whatsApp = await Connected.open({});
      final ended = expectLater(
        whatsApp.run,
        problem(fault, needsOwner: needsOwner),
      );
      whatsApp.client.drop(WaClosed(end));
      await ended;
    });
  }

  test(
    'another connection with the same link is waited for twice, and then the '
    'owner is asked',
    () async {
      final client = FakeWhatsApp(account: FakeWhatsApp.sample);
      final clock = ManualClock();
      final adapter = WhatsAppChannel(() async => client)
          .open(setupOf({}, clock: clock));

      /// What the adapter says when it is pushed out after [lifetime].
      Future<ChannelProblem> replacedAfter(Duration lifetime) async {
        final link = RecordingLink();
        final ended = adapter
            .run(link, CancelToken())
            .then<Object?>((_) => null, onError: (Object error) => error);
        await link.onConnected;
        clock.advance(lifetime);
        client.drop(const WaClosed(WaEnd.replaced));
        return await ended as ChannelProblem;
      }

      // Another phone waits as long as this one and then pushes it out again.
      const other = Duration(minutes: 5);
      for (var i = 0; i < 2; i++) {
        final problem = await replacedAfter(other);
        expect(problem.needsOwner, isFalse);
        expect(problem.retryAfter, other);
      }
      expect((await replacedAfter(other)).needsOwner, isTrue);

      // The owner has seen to it. A day later it is something new.
      expect((await replacedAfter(other)).needsOwner, isFalse);
      expect((await replacedAfter(other)).needsOwner, isFalse);
      const day = Duration(days: 1);
      expect((await replacedAfter(day)).needsOwner, isFalse);
      expect((await replacedAfter(other)).needsOwner, isFalse);
      expect((await replacedAfter(other)).needsOwner, isTrue);
    },
  );

  test('connects anew at once when the server asks for it', () async {
    final whatsApp = await Connected.open({});
    whatsApp.client.drop(const WaClosed(WaEnd.restart));
    await Future.doWhile(() async {
      await Future<void>.delayed(Duration.zero);
      return whatsApp.client.connections < 2;
    });
    whatsApp.client.drop(const WaClosed(WaEnd.lost));
    await expectLater(
      whatsApp.run,
      problem(ChannelFault.unreachable, needsOwner: false),
    );
  });

  test('gives up when the server asks for it again and again', () async {
    final client = FakeWhatsApp(account: FakeWhatsApp.sample)
      ..connectProblem = const WaClosed(WaEnd.restart);
    final adapter = WhatsAppChannel(() async => client).open(setupOf({}));
    await expectLater(
      adapter.run(RecordingLink(), CancelToken()),
      problem(ChannelFault.unreachable, needsOwner: false),
    );
    expect(client.connections, lessThan(6));
  });

  test('a server that accepts each time and then sends away is no server that '
      'works', () async {
    final client = FakeWhatsApp(account: FakeWhatsApp.sample);
    final clock = ManualClock();
    final whatsApp = await Connected.open({}, client: client, clock: clock);
    var isOver = false;
    whatsApp.run.whenComplete(() => isOver = true).ignore();
    Future<void> restart() async {
      final before = client.connections;
      client.drop(const WaClosed(WaEnd.restart));
      for (var i = 0; client.connections == before && !isOver; i++) {
        if (i > 1000) fail('It neither ends nor connects');
        await Future<void>.delayed(Duration.zero);
      }
    }

    // As every hour or so.
    for (var i = 0; i < 10; i++) {
      clock.advance(const Duration(hours: 1));
      await restart();
    }
    expect(isOver, isFalse);
    for (var i = 0; i < 10 && !isOver; i++) {
      await restart();
    }
    await expectLater(
      whatsApp.run,
      problem(ChannelFault.unreachable, needsOwner: false),
    );
    expect(client.connections, lessThan(16));
  });

  test('tells about a network that stands in between, and goes on', () async {
    final client = FakeWhatsApp(account: FakeWhatsApp.sample)
      ..connectProblem = const WaClosed(WaEnd.notWhatsApp);
    final link = RecordingLink();
    final adapter = WhatsAppChannel(() async => client).open(setupOf({}));
    await expectLater(
      adapter.run(link, CancelToken()),
      problem(ChannelFault.addressWrong, needsOwner: false),
    );
    expect(link.limits.single?.fault, ChannelFault.addressWrong);

    client.connectProblem = null;
    final cancel = CancelToken();
    final run = adapter.run(link, cancel);
    await link.onConnected;
    expect(link.limits.last, isNull);
    cancel.cancel();
    await run;
  });

  test('without a link, or with another account, it asks for one', () async {
    for (final account in [
      null,
      const WaAccount(
        id: WaChatId('34699999999@s.whatsapp.net'),
        number: '34699999999',
      ),
    ]) {
      final client = FakeWhatsApp(account: account);
      final channel = WhatsAppChannel(() async => client);
      final setup = setupOf({});
      await expectLater(
        channel.open(setup).run(RecordingLink(), CancelToken()),
        problem(ChannelFault.linkEnded, needsOwner: true),
      );
      await expectLater(
        channel.verify(setup, CancelToken()),
        problem(ChannelFault.linkEnded, needsOwner: true),
      );
      expect(client.connections, 0);
    }
  });

  test('a message that was not stored ends the connection', () async {
    final whatsApp = await Connected.open({'mode': 'number'});
    whatsApp.link.onReceive = (_) async => throw const FormatException('full');
    final ended = expectLater(whatsApp.run, throwsFormatException);
    await expectLater(
      whatsApp.client.receive('Hello', from: anaNumber),
      throwsFormatException,
      reason: 'the client keeps it for the next connection',
    );
    await ended;
  });

  group('When the connection has died without a word', () {
    Future<void> check(Connected whatsApp) =>
        (whatsApp.adapter as ChecksConnection).checkConnection();

    test('the phone finds out when it wakes', () async {
      final whatsApp = await Connected.open({});
      await check(whatsApp);
      expect(whatsApp.client.isRunning, isTrue);

      whatsApp.client.isDead = true;
      final ended = expectLater(
        whatsApp.run,
        problem(ChannelFault.unreachable, needsOwner: false),
      );
      await check(whatsApp);
      await ended;
      await check(whatsApp);
      expect(whatsApp.client.checks, 2, reason: 'there is nothing to look at');
    });

    test('an answer waits for the next one', () async {
      final whatsApp = await Connected.open({});
      whatsApp.client.isDead = true;
      expect(await whatsApp.send('Yes', to: ownId), isA<SendDeferred>());
      expect(whatsApp.client.sent, isEmpty);
    });
  });

  group('For a moment in the background', () {
    late FakeWhatsApp client;
    late ChannelAdapter adapter;
    late RecordingLink link;

    setUp(() {
      client = FakeWhatsApp(account: FakeWhatsApp.sample);
      adapter = WhatsAppChannel(() async => client).open(setupOf({}));
      link = RecordingLink();
    });

    test('it takes what waited, and can answer', () async {
      client.waiting.add(
        WaMessage(
          key: const WaMessageKey(
            chat: WaChatId(ownId),
            id: 'W1',
            sender: WaChatId(ownId),
            isOurs: true,
          ),
          at: DateTime.now(),
          text: 'Still there?',
          isOld: true,
        ),
      );
      await adapter.sync(link, CancelToken());
      expect((link.events.single as MessageReceived).text, 'Still there?');
      expect(client.waiting, isEmpty);
      expect(client.isRunning, isFalse);

      final outcome = await adapter.send(
        OutgoingMessage(target: target(ownId), text: 'Yes'),
        cancel: CancelToken.never,
      );
      expect(outcome, isA<SendSucceeded>());
      expect(client.isRunning, isFalse, reason: 'it keeps no connection');
    });

    test('an answer waits when there is no way to WhatsApp', () async {
      client.connectProblem = const WaClosed(WaEnd.lost);
      final outcome = await adapter.send(
        OutgoingMessage(target: target(ownId), text: 'Yes'),
        cancel: CancelToken.never,
      );
      expect(outcome, isA<SendDeferred>());
    });
  });
}
