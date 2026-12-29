import 'dart:async';

import 'package:fc_channels/fc_channels.dart';
import 'package:fc_channels/testing.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'support/bench.dart';
import 'support/timers.dart';
import 'support/wrapped_runtime.dart';

void main() {
  group('settings', () {
    test('are checked first, and a failure changes nothing', () async {
      final bench = await Bench.open(isConnected: false);
      expect(bench.view.isConfigured, isFalse);
      bench.channel.verifyProblem = const ChannelProblem.needsOwner(
        'This token is wrong.',
        fault: ChannelFault.tokenRejected,
      );
      await expectLater(
        bench.hub.configure('telegram', secrets: {'token': 'bad'}),
        throwsA(
          isA<RuntimeRefusal>()
              .having((it) => it.detail, 'detail', 'This token is wrong.')
              .having(
                (it) => ChannelFault.of(it)?.fault,
                'fault',
                ChannelFault.tokenRejected,
              ),
        ),
      );
      expect(bench.phone.host.secrets.values.keys, isNot(contains('token')));
      expect(bench.settings, isEmpty);
      expect(bench.view.state, 'off');
    });

    test('are kept for later when the service is out of reach', () async {
      final bench = await Bench.open(isConnected: false);
      const outage = ChannelProblem.passing(
        'No route to host',
        fault: ChannelFault.unreachable,
      );
      bench.channel
        ..verifyProblem = outage
        ..connectProblem = outage;
      Future<void> save({required bool canWait}) => bench.hub.configure(
        'telegram',
        secrets: {'token': 'good'},
        canWait: canWait,
      );
      await expectLater(save(canWait: false), throwsA(isA<RuntimeRefusal>()));
      expect(bench.view.isConfigured, isFalse);

      await save(canWait: true);
      expect(bench.view.isConfigured, isTrue);
      expect(bench.view.isEnabled, isTrue);
      expect(bench.phone.host.secrets.values['channel_telegram_token'], 'good');
      // Nobody has to do anything when the network is there again.
      bench.channel
        ..verifyProblem = null
        ..connectProblem = null;
      await bench.until(() => bench.hub.canSend('telegram'));
      expect(bench.view.accountName, bench.channel.account.name);
    });

    test('that are wrong are not kept for later', () async {
      final bench = await Bench.open(isConnected: false);
      bench.channel.verifyProblem = const ChannelProblem.needsOwner(
        'This token is wrong.',
        fault: ChannelFault.tokenRejected,
      );
      await expectLater(
        bench.hub.configure(
          'telegram',
          secrets: {'token': 'bad'},
          canWait: true,
        ),
        throwsA(isA<RuntimeRefusal>()),
      );
      expect(bench.view.isConfigured, isFalse);
      expect(bench.settings, isEmpty);
    });

    test('that the configuration refuses put the secret back', () async {
      final bench = await Bench.open();
      await expectLater(
        bench.hub.configure(
          'telegram',
          settings: {'dm_policy': 'nonsense'},
          secrets: {'token': 'other'},
        ),
        throwsA(isA<RuntimeRefusal>()),
      );
      expect(bench.phone.host.secrets.values['channel_telegram_token'], 'good');
      expect(bench.channel.connections, 1);
    });

    test('without a secret keep the stored one, and null removes it', () async {
      final bench = await Bench.open(
        channel: FakeChannel(
          fields: const [
            ChannelField(key: 'token', label: 'Bot token', isSecret: true),
            ChannelField(
              key: 'login',
              label: 'Sign-in',
              isSecret: true,
              isRequired: false,
            ),
            ChannelField(key: 'server', label: 'Server', isRequired: false),
          ],
        ),
      );
      final kept = bench.phone.host.secrets.values;
      Future<void> save(Map<String, String?> secrets) => bench.hub.configure(
        'telegram',
        settings: {'server': 'x'},
        secrets: secrets,
      );
      await save({'login': 'a:b'});
      await save({});
      await save({'token': '', 'login': ' '});
      expect(kept['channel_telegram_token'], 'good');
      expect(kept['channel_telegram_login'], 'a:b');
      await save({'login': null});
      expect(kept, isNot(contains('channel_telegram_login')));
      expect(bench.channel.opened.last.secrets, {'token': 'good'});
    });

    test('that the keychain takes only in part are put back', () async {
      final bench = await Bench.open(
        channel: FakeChannel(
          fields: const [
            ChannelField(key: 'token', label: 'Bot token', isSecret: true),
            ChannelField(
              key: 'app_token',
              label: 'App token',
              isSecret: true,
              isRequired: false,
            ),
          ],
        ),
        wrap: (runtime) =>
            WrappedRuntime(runtime, host: _HalfBrokenHost(runtime.host)),
      );
      await expectLater(
        bench.hub.configure(
          'telegram',
          secrets: {'token': 'new', 'app_token': 'new'},
        ),
        throwsA(isA<RuntimeRefusal>()),
      );
      expect(bench.phone.host.secrets.values['channel_telegram_token'], 'good');
      expect(bench.channel.connections, 1);
    });

    test('never keep a secret, and refuse unknown keys', () async {
      final bench = await Bench.open(isConnected: false);
      for (final settings in [
        {'token': 'good'},
        {'alow_from': <Object?>[]},
        {
          'server': ['a'],
        },
      ]) {
        await expectLater(
          bench.hub.configure('telegram', settings: settings),
          throwsA(isA<RuntimeRefusal>()),
        );
      }
      expect(bench.channel.verified, isEmpty);
      await expectLater(
        bench.hub.configure('telegram', settings: {'server': 'x'}),
        throwsA(isA<RuntimeRefusal>()),
        reason: 'the token is missing',
      );
    });

    test('about people do not break the connection', () async {
      final bench = await Bench.open();
      await bench.hub.configure('telegram', settings: {'dm_policy': 'off'});
      await bench.phone.runtime.config.patch({
        'channels': {
          'telegram': {'show_progress': false},
        },
      });
      await pumpEventQueue();
      expect(bench.channel.connections, 1);
      expect(bench.channel.verified, hasLength(1));
      await bench.channel.receive('Hi');
      await pumpEventQueue();
      expect(bench.phone.model.requests, isEmpty);
    });

    test('changed elsewhere are followed', () async {
      final bench = await Bench.open();
      Future<void> patch(JsonMap settings) => bench.phone.runtime.config.patch({
        'channels': {'telegram': settings},
      });
      await patch({'server': 'https://bots.example'});
      await bench.until(() => bench.channel.connections == 2);
      expect(bench.channel.opened.last.field('server'), 'https://bots.example');
      await patch({'enabled': false});
      await bench.until(() => bench.view.state == 'off');
      expect(bench.channel.isRunning, isFalse);
      await patch({'enabled': true, 'agent': 'gone'});
      await bench.until(() => bench.view.state == 'needs_attention');
      expect(bench.view.detail, contains('"gone" does not exist'));
    });

    test('of another bot forget what was known about the first', () async {
      final bench = await Bench.open();
      bench.channel.link.remember('offset', '7');
      await bench.channel.receive('Hi', id: 'e1');
      await bench.sent(1);
      bench.channel.account = const ChannelAccount(id: 'bot2', name: '@two');
      await bench.hub.configure('telegram', secrets: {'token': 'two'});
      await bench.channel.connected;
      expect(bench.channel.link.recall('offset'), isNull);
      expect(bench.view.accountName, '@two');
    });

    test('cannot be checked when the kind has a mistake', () async {
      final bench = await Bench.open();
      bench.channel.openError = StateError('bug');
      await bench.hub.configure('telegram', settings: {'server': 'x'});
      expect(bench.view.state, 'needs_attention');
      expect(bench.view.detail, contains('Telegram'));
      bench.channel.openError = null;
      await bench.hub.setEnabled('telegram', enabled: true);
      await bench.until(() => bench.view.state == 'connected');
    });

    test('what the old account still tells is not remembered', () async {
      final bench = await Bench.open();
      final link = bench.channel.link;
      bench.channel
        ..account = const ChannelAccount(id: 'bot2', name: '@two')
        ..onStop = () async => link.remember('offset', '9');
      await bench.hub.configure('telegram', secrets: {'token': 'two'});
      await bench.channel.connected;
      expect(bench.channel.link.recall('offset'), isNull);
    });

    test('without the token turn the channel off', () async {
      final bench = await Bench.open();
      final view = await bench.hub.configure(
        'telegram',
        secrets: {'token': null},
      );
      expect(view.isConfigured, isFalse);
      expect(view.state, 'off');
      expect(
        bench.phone.host.secrets.values.keys,
        isNot(contains('channel_telegram_token')),
      );
      await expectLater(
        bench.hub.setEnabled('telegram', enabled: true),
        throwsA(isA<RuntimeRefusal>()),
      );
    });

    test('wait for the phone to be unlocked', () async {
      final bench = await Bench.open();
      await bench.hub.close();
      final host = LockedHost(bench.phone.host);
      final hub = LocalChannelHub(
        WrappedRuntime(bench.phone.runtime, host: host),
        kinds: [bench.channel],
        http: bench.http,
      );
      addTearDown(hub.close);
      await hub.start();
      final locked = hub.channels.single;
      expect(locked.isConfigured, isTrue);
      expect(locked.detail, startsWith('Unlock the phone'));
      await expectLater(
        hub.configure('telegram', secrets: {'token': 'new'}),
        throwsA(isA<RuntimeRefusal>()),
      );
      host.isLocked = false;
      bench.phone.host.status = const DeviceStatus(isForeground: false);
      await bench.until(() => hub.canSend('telegram'));
      expect(bench.channel.opened.last.secrets, {'token': 'good'});
    });

    test('a part that does not work is shown while it is connected', () async {
      final bench = await Bench.open();
      const problem = ChannelProblem.needsOwner(
        'It may not read',
        fault: ChannelFault.messageContentIntent,
        details: ['https://example.com/bot'],
      );
      var changes = 0;
      final watching = bench.hub.changes.listen((_) => changes++);
      addTearDown(watching.cancel);
      bench.channel.link
        ..limited(problem)
        ..limited(problem);
      expect(bench.view.state, 'connected');
      expect(bench.view.fault, ChannelFault.messageContentIntent);
      expect(bench.view.faultDetails, ['https://example.com/bot']);
      expect(bench.view.needsOwner, isTrue);
      expect(bench.hub.canSend('telegram'), isTrue);
      bench.channel.link.limited(null);
      expect(bench.view.needsOwner, isFalse);
      await pumpEventQueue();
      expect(changes, inInclusiveRange(1, 2));

      // "Try again" makes a new connection, which finds out anew.
      bench.channel.link.limited(problem);
      final before = bench.channel.connections;
      await bench.hub.setEnabled('telegram', enabled: true);
      await bench.until(() => bench.view.state == 'connected');
      expect(bench.channel.connections, before + 1);
      expect(bench.view.needsOwner, isFalse);
    });

    test('turning a channel on again tries again', () async {
      final bench = await Bench.open();
      bench.channel.connectProblem = const ChannelProblem.needsOwner(
        'Revoked',
        fault: ChannelFault.scopesMissing,
        details: ['chat:write'],
      );
      bench.channel.fail(const ChannelProblem.passing('lost'));
      await bench.until(() => bench.view.state == 'needs_attention');
      expect(bench.view.detail, 'Revoked');
      expect(bench.view.fault, ChannelFault.scopesMissing);
      expect(bench.view.faultDetails, ['chat:write']);
      bench.channel.connectProblem = null;
      await bench.hub.setEnabled('telegram', enabled: true);
      await bench.until(() => bench.view.state == 'connected');
      expect(bench.view.detail, isNull);
      expect(bench.view.fault, isNull);
    });
  });

  group('sending', () {
    const message = OutgoingMessage(
      target: DeliveryTarget(channel: 'telegram', chatId: 'ana'),
      text: 'x',
    );

    test('says what happened, never more', () async {
      final bench = await Bench.open();
      bench.channel.onSend = (_, _) async => throw StateError('bug');
      expect(await bench.hub.send(message), isA<SendUncertain>());
      bench.channel.onSend = (_, _) async => const SendRefused('blocked');
      expect(await bench.hub.send(message), isA<SendRefused>());
      bench.phone.host.status = const DeviceStatus(isOnline: false);
      expect(bench.hub.canSend('telegram'), isFalse);
      expect(await bench.hub.send(message), isA<SendDeferred>());
      expect(bench.hub.canSend('fax'), isFalse);
      const fax = OutgoingMessage(
        target: DeliveryTarget(channel: 'fax', chatId: '1'),
        text: 'x',
      );
      expect(await bench.hub.send(fax), isA<SendRefused>());
    });

    test('called off before its turn, nothing was sent', () async {
      final bench = await Bench.open();
      final gate = Completer<SendOutcome>();
      bench.channel.onSend = (_, _) => gate.future;
      final first = bench.hub.send(message);
      final cancel = CancelToken();
      final second = bench.hub.send(message, cancel: cancel);
      cancel.cancel();
      gate.complete(const SendSucceeded(['1']));
      expect(await first, isA<SendSucceeded>());
      expect(await second, isA<SendDeferred>());
    });

    test(
      'an answer written offline goes out when the network is back',
      () async {
        final bench = await Bench.open();
        final gate = bench.phone.model.waits(then: 'Late.');
        await bench.channel.receive('Hi');
        await gate.reached;
        bench.phone.host.status = const DeviceStatus(isOnline: false);
        gate.open();
        await bench.phone.next<TurnCompleted>();
        await pumpEventQueue();
        expect(bench.texts, isEmpty);
        bench.phone.host.status = const DeviceStatus();
        await bench.sent(1);
        expect(bench.texts, ['Late.']);
      },
    );
  });

  test('nobody waits who was let in while the app was closed', () async {
    final bench = await Bench.open();
    for (final sender in ['eve', 'joe']) {
      await bench.channel.receive('Let me in', from: sender);
    }
    expect(bench.hub.requests, hasLength(2));
    await bench.crash(
      meanwhile: () => bench.phone.runtime.config.patch({
        'channels': {
          bench.channel.id: {
            'allow_from': ['ana', 'eve'],
          },
        },
      }),
    );
    expect(bench.hub.requests.map((request) => request.senderId), ['joe']);
  });

  test('the app sleeps, looks for messages when woken, and wakes up', () async {
    final bench = await Bench.open();
    final Bench(:hub, :channel, :phone) = bench;
    final wakes = phone.host.wakes;
    int looks() => channel.log.where((line) => line == 'sync').length;
    wakes.wake();
    await pumpEventQueue();
    // Connected, so what waits comes by itself.
    expect(looks(), 0);

    await hub.suspend();
    expect(channel.isRunning, isFalse);
    expect(hub.canSend(channel.id), isFalse);
    channel.waiting.add(channel.message('Are you there?'));
    wakes.wake();
    await bench.sent(1);
    // The word of the routine it was woken for goes out too.
    expect(hub.canSend(channel.id), isTrue);
    expect(channel.isRunning, isFalse);

    // A service that does not answer does not keep the phone awake.
    final given = Completer<void>();
    channel.onSync = (_, cancel) {
      cancel.onCancel((_) => given.complete());
      return Completer<void>().future;
    };
    wakes.wake();
    await given.future;
    await bench.until(() => phone.host.leases.held.isEmpty);
    await hub.resume();
    await channel.connected;
    wakes.wake();
    await pumpEventQueue();
    expect(looks(), 2);
  });

  test('a phone that wakes looks at the connections it keeps', () async {
    final bench = await Bench.open();
    final Bench(:hub, :channel, :phone) = bench;
    expect(channel.checks, 0);
    phone.host.wakes.wake();
    await bench.until(() => channel.checks == 1);
    await bench.until(() => phone.host.leases.held.isEmpty);

    await hub.suspend();
    phone.host.wakes.wake();
    await pumpEventQueue();
    expect(channel.checks, 1, reason: 'there is no connection to look at');
  });

  test('another network is a reason to look as well', () async {
    final bench = await Bench.open();
    final Bench(:hub, :channel) = bench;
    await hub.networkChanged();
    expect(channel.checks, 1);

    await hub.suspend();
    await hub.networkChanged();
    expect(channel.checks, 1);
    expect(channel.log, isNot(contains('sync')));
  });

  test('nothing new goes out once the app is about to sleep', () async {
    final bench = await Bench.open();
    final gate = Completer<SendOutcome>();
    bench.channel.onSend = (_, _) => gate.future;
    OutgoingMessage message(String text) => OutgoingMessage(
      target: const DeliveryTarget(channel: 'telegram', chatId: 'ana'),
      text: text,
    );
    final first = bench.hub.send(message('one'));
    final second = bench.hub.send(message('two'));
    final suspending = bench.hub.suspend();
    await pumpEventQueue();
    expect(bench.hub.canSend('telegram'), isFalse);
    gate.complete(const SendSucceeded(['1']));
    expect(await first, isA<SendSucceeded>());
    expect(await second, isA<SendDeferred>());
    await suspending;
    expect(bench.texts, ['one']);
    await bench.hub.resume();
    await bench.until(() => bench.hub.canSend('telegram'));
  });

  test('closing does not wait for a check of settings', () async {
    final bench = await Bench.open();
    bench.channel.onVerify = () => Completer<void>().future;
    final checking = expectLater(
      bench.hub.configure('telegram', secrets: {'token': 'new'}),
      throwsA(
        isA<RuntimeRefusal>().having(
          (refusal) => refusal.reason,
          'reason',
          RefusalReason.runtimeDraining,
        ),
      ),
    );
    await bench.until(() => bench.channel.verified.length == 2);
    await bench.hub.close().timeout(const Duration(seconds: 10));
    await checking;
    expect(bench.phone.host.secrets.values['channel_telegram_token'], 'good');
  });

  test('closing does not wait for ever for an adapter that hangs', () async {
    final bench = await Bench.open();
    bench.channel.onSend = (_, _) => Completer<SendOutcome>().future;
    await bench.channel.receive('Hello', from: 'eve');
    await bench.hub.close().timeout(const Duration(seconds: 10));
    expect(bench.hub.canSend('telegram'), isFalse);
  });

  test('connected and idle, there is no timer', () async {
    // Its housekeeping has a timer of its own, so it is opened outside.
    final phone = await TestRuntime.open(tearDown: addTearDown);
    await countTimers((timers) async {
      final bench = await Bench.open(
        phone: phone,
        channel: FakeChannel(
          traits: const ChannelTraits(
            directPreview: PreviewSupport.message,
            previewInterval: Duration(milliseconds: 2),
            typingInterval: Duration(milliseconds: 5),
          ),
        ),
      );
      bench.phone.model
        ..calls('todo_list', {}, 'Let me see.')
        ..says(
          'Done and done.',
          chunk: 2,
          pause: const Duration(milliseconds: 2),
        );
      await bench.channel.receive('Hi');
      await bench.sent(1);
      await bench.channel.receive('Hi', from: 'eve');
      await bench.sent(2);
      await bench.until(() => bench.phone.host.leases.held.isEmpty);
      await bench.until(() => timers.active == 0);
      final before = bench.channel.log.length;
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(timers.active, 0);
      expect(bench.channel.log, hasLength(before));
    });
  });

  test('closing leaves nothing behind', () async {
    final host = FakeHost();
    final bench = await Bench.open(host: host);
    bench.phone.model.hangs();
    await bench.channel.receive('Hi');
    await bench.hub.close();
    expect(bench.channel.isRunning, isFalse);
    expect(bench.hub.canSend('telegram'), isFalse);
    await bench.phone.close();
    expect(host.hasListeners, isFalse);
  });
}

/// Cannot store the secret `app_token`.
final class _HalfBrokenHost extends LockedHost {
  _HalfBrokenHost(super.real) {
    isLocked = false;
  }

  @override
  Future<void> write(String name, String value) => name.endsWith('app_token')
      ? throw const FormatException('broken')
      : super.write(name, value);
}
