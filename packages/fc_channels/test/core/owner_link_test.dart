import 'package:fc_channels/fc_channels.dart';
import 'package:fc_channels/testing.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';
import 'package:test/test.dart';

import 'support/bench.dart';
import 'support/wrapped_runtime.dart';

/// The owner opens the chat with a link of their phone, and is known.
void main() {
  Future<Bench> open({
    JsonMap rules = const {},
    Clock clock = const SystemClock(),
    ChannelTraits traits = const ChannelTraits(canStartWithCode: true),
    ClawRuntime Function(ClawRuntime runtime)? wrap,
  }) => Bench.open(
    clock: clock,
    wrap: wrap,
    channel: FakeChannel(traits: traits),
    rules: {'allow_from': null, 'owners': null, ...rules},
  );

  String codeOf(Bench bench) => bench.hub.makeOwnerCode(bench.channel.id);

  const greeting = 'Now I know that it is you.';

  /// Everything a model was given.
  String heard(Bench bench) => [
    for (final request in bench.phone.model.requests)
      for (final message in request.messages) message.text,
    for (final request in bench.phone.model.requests) request.system.context,
  ].join('\n');

  test('whoever starts the bot with it is the owner and is greeted', () async {
    final bench = await open();
    await bench.channel.receive('/start ${codeOf(bench)}', from: 'me');
    await bench.sent(1);
    expect(bench.texts.single, startsWith(greeting));
    expect(bench.channel.sent.single.target.chatId, 'me');
    expect(bench.settings['owners'], ['me']);
    expect(bench.view.isOwnerKnown, isTrue);
    expect(bench.view.names, {'me': 'Name of me'});
    expect(bench.hub.requests, isEmpty);
    expect(bench.phone.host.notifier.history, isEmpty);
    expect(bench.phone.model.requests, isEmpty);

    bench.phone.model.says('Hello');
    await bench.channel.receive('Hi', from: 'me');
    await bench.sent(2);
    expect(heard(bench), contains('talking with your owner'));
  });

  test('it works once', () async {
    final bench = await open();
    final code = codeOf(bench);
    await bench.channel.receive('/start $code', from: 'me');
    await bench.sent(1);
    await bench.channel.receive('/start $code', from: 'eve');
    await bench.sent(2);
    expect(bench.texts.last, startsWith('Hello. I only answer people'));
    expect(bench.settings['owners'], ['me']);
    expect(bench.hub.requests.single.senderId, 'eve');
    expect(bench.hub.requests.single.preview, '/start');
  });

  test('of two at the same moment only one becomes the owner', () async {
    final bench = await open();
    final code = codeOf(bench);
    await Future.wait([
      bench.channel.receive('/start $code', from: 'me'),
      bench.channel.receive('/start $code', from: 'eve'),
    ]);
    await bench.sent(2);
    expect(bench.settings['owners'], ['me']);
  });

  test(
    'it works for ten minutes, whatever the clock of the phone says',
    () async {
      final clock = ManualClock(DateTime.now().toUtc());
      final bench = await open(clock: clock);
      final late = codeOf(bench);
      clock
        ..advance(OwnerLink.lasts)
        ..jumpTo(DateTime.now());
      await bench.channel.receive('/start $late', from: 'eve');
      await bench.sent(1);
      expect(bench.settings['owners'], isNull);
      final code = codeOf(bench);
      clock.advance(OwnerLink.lasts - const Duration(seconds: 1));
      await bench.channel.receive('/start $code', from: 'me');
      await bench.sent(2);
      expect(bench.settings['owners'], ['me']);
    },
  );

  test(
    'a wrong code, or one of an older link, makes nobody an owner',
    () async {
      final bench = await open();
      final older = codeOf(bench);
      final code = codeOf(bench);
      expect(code, isNot(older));
      expect(code, matches(RegExp(r'^[A-Za-z0-9_-]{22}$')));
      for (final (index, text) in [
        '/start $older',
        '/start ${code.substring(1)}',
        '/start ${code}A',
        '/start ${code.split('').reversed.join()}',
        '/start',
      ].indexed) {
        await bench.channel.receive(text, from: 'eve$index');
      }
      // No more than three wait, and the rest gets no answer.
      await bench.sent(3);
      await bench.channel.receive(
        '',
        from: 'mallory',
        forwarded: [ForwardedMessage(text: '/start $code')],
      );
      await bench.channel.deliver(
        bench.channel.message('/start $code', from: 'robot', isBot: true),
      );
      expect(bench.settings['owners'], isNull);
      await bench.channel.receive('/start $code', from: 'me');
      await pumpEventQueue();
      expect(bench.settings['owners'], isNull, reason: 'the bot has spent it');

      // Those who only wait do not keep the owner out.
      await bench.channel.receive('/start ${codeOf(bench)}', from: 'me');
      await bench.sent(4);
      expect(bench.settings['owners'], ['me']);
    },
  );

  test('in a group it proves nothing, and is of no use afterwards', () async {
    final bench = await open(
      rules: {
        'allow_from': ['ana'],
        'groups': {
          'club': {'enabled': true, 'require_mention': false},
        },
      },
    );
    final code = codeOf(bench);
    bench.phone.model.says('Hello');
    await bench.channel.receive('/start $code', from: 'ana', group: 'club');
    await bench.sent(1);
    expect(heard(bench), isNot(contains(code)));
    expect(bench.settings['owners'], isNull);

    await bench.channel.receive('/start $code', from: 'eve');
    await bench.sent(2);
    expect(bench.settings['owners'], isNull);
  });

  test('a code that is over reaches no model', () async {
    final bench = await open(rules: {'dm_policy': 'open'});
    final older = codeOf(bench);
    codeOf(bench);
    bench.phone.model.says('Hello');
    await bench.channel.receive('/start $older', from: 'eve');
    await bench.sent(1);
    expect(heard(bench), contains('/start'));
    expect(heard(bench), isNot(contains(older)));
    expect(bench.settings['owners'], isNull);
  });

  test('somebody who gets answers already can prove it as well', () async {
    final bench = await open(
      rules: {
        'allow_from': ['me'],
      },
    );
    bench.phone.model.says('Hello');
    await bench.channel.receive('Hi', from: 'me');
    await bench.sent(1);
    // The phone asks about them, and was told that it is somebody else.
    await bench.hub.decide(
      bench.hub.requests.single.id,
      allow: true,
      isOwner: false,
    );
    await bench.channel.receive('/start ${codeOf(bench)}', from: 'me');
    await bench.sent(2);
    expect(bench.texts.last, startsWith(greeting));
    expect(bench.settings['owners'], ['me']);
  });

  test('the question on the phone goes away with it', () async {
    final bench = await open();
    await bench.channel.receive('Hi', from: 'me');
    await bench.sent(1);
    await bench.channel.receive('/start ${codeOf(bench)}', from: 'me');
    await bench.sent(2);
    expect(bench.hub.requests, isEmpty);
    expect(bench.phone.host.notifier.visible, isEmpty);
  });

  for (final policy in ['allowlist', 'off']) {
    test('it opens no door that the owner has closed: $policy', () async {
      final bench = await open(rules: {'dm_policy': policy});
      await bench.channel.receive('/start ${codeOf(bench)}', from: 'me');
      await pumpEventQueue();
      expect(bench.settings['owners'], isNull);
      expect(bench.texts, isEmpty);
    });
  }

  test('it is over once the owner has said who they are', () async {
    final bench = await open();
    final code = codeOf(bench);
    await bench.hub.configure(
      bench.channel.id,
      settings: {
        'owners': ['me'],
      },
    );
    await bench.channel.receive('/start $code', from: 'eve');
    await bench.sent(1);
    expect(bench.settings['owners'], ['me']);
  });

  test('it is over when the messenger is turned off', () async {
    final bench = await open();
    final code = codeOf(bench);
    await bench.hub.setEnabled(bench.channel.id, enabled: false);
    await bench.hub.setEnabled(bench.channel.id, enabled: true);
    await bench.until(() => bench.hub.canSend(bench.channel.id));
    await bench.channel.receive('/start $code', from: 'eve');
    await bench.sent(1);
    expect(bench.settings['owners'], isNull);
  });

  test('it is only in memory: a new process does not know it', () async {
    final bench = await open();
    final code = codeOf(bench);
    await bench.crash();
    await bench.channel.receive('/start $code', from: 'me');
    await bench.sent(1);
    expect(bench.settings['owners'], isNull);
    expect(bench.hub.requests.single.mayBeOwner, isTrue);
  });

  test('a message that comes again changes nothing', () async {
    final bench = await open();
    final text = '/start ${codeOf(bench)}';
    await bench.channel.receive(text, from: 'me', id: 'first');
    await bench.sent(1);
    await bench.channel.receive(text, from: 'me', id: 'first');
    await bench.crash();
    await bench.channel.receive(text, from: 'me', id: 'first');
    await pumpEventQueue();
    expect(bench.texts, hasLength(1));
  });

  test('it still works when the phone could not write it down', () async {
    late FullDisk disk;
    final bench = await open(
      wrap: (runtime) =>
          WrappedRuntime(runtime, config: disk = FullDisk(runtime.config)),
    );
    final text = '/start ${codeOf(bench)}';
    disk.isFull = true;
    await expectLater(
      bench.channel.receive(text, from: 'me', id: 'first'),
      throwsA(isA<RuntimeRefusal>()),
    );
    expect(bench.texts, isEmpty);
    disk.isFull = false;
    await bench.channel.receive(text, from: 'me', id: 'first');
    await bench.sent(1);
    expect(bench.settings['owners'], ['me']);
  });

  test('it is in no log and nowhere on disk', () async {
    final lines = <String>[];
    Logger.root.level = Level.ALL;
    final logs = Logger.root.onRecord.listen(
      (record) => lines.add(
        '${record.message} ${record.object} ${record.error} '
        '${record.stackTrace}',
      ),
    );
    addTearDown(logs.cancel);
    final bench = await open();
    final older = codeOf(bench);
    final code = codeOf(bench);
    bench.channel.onSend = (message, cancel) async =>
        throw StateError('Not sent: ${message.text}');
    await bench.channel.receive('/start $older', from: 'eve');
    await bench.channel.receive('/start $code', from: 'me');
    await pumpEventQueue();
    expect(bench.settings['owners'], ['me']);
    expect(lines, isNotEmpty);
    final stored = bench.phone.runtime.storage.readAll('').values;
    for (final code in [older, code]) {
      expect(lines.join('\n'), isNot(contains(code)));
      expect(stored.join('\n'), isNot(contains(code)));
    }
  });

  test('only a messenger that passes it on has one', () async {
    final bench = await open(traits: const ChannelTraits());
    expect(
      () => codeOf(bench),
      throwsA(
        isA<RuntimeRefusal>().having(
          (refusal) => refusal.reason,
          'reason',
          RefusalReason.invalidParams,
        ),
      ),
    );
    expect(
      () => bench.hub.makeOwnerCode('pager'),
      throwsA(isA<RuntimeRefusal>()),
    );
  });
}
