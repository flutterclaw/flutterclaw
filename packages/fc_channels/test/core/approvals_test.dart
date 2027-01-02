import 'package:fc_channels/fc_channels.dart';
import 'package:fc_channels/testing.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart' show ShiftedClock;
import 'package:test/test.dart';

import 'support/light.dart';

void main() {
  group('an approval', () {
    test('is asked in the direct chat of the owner', () async {
      final bench = await openWithLight();
      bench.phone.model
        ..calls('flash')
        ..says('It is on.');
      await bench.channel.receive('Light!', from: 'me');
      await bench.until(() => bench.channel.questions.isNotEmpty);
      final question = bench.channel.questions.single;
      expect(question.target.chatId, 'me');
      expect(
        [for (final button in question.buttons) button.label],
        [
          'Allow once',
          if (question.buttons.length == 3) 'Always',
          'Don’t allow',
        ],
      );
      await bench.channel.press('Allow once', from: 'me');
      await bench.sent(1);
      expect(bench.texts, ['It is on.']);
      expect(bench.phone.host.tools.calls, hasLength(1));
      expect(question.closedWith, endsWith('Allowed once.'));
      // People tap twice, and the outcome stays readable.
      await bench.channel.press('Allow once', from: 'me');
      await pumpEventQueue();
      expect(question.closedWith, endsWith('Allowed once.'));
      await bench.crash();
      await bench.channel.press('Allow once', from: 'me');
      await bench.until(
        () => question.closedWith == 'This question is closed.',
      );
      expect(bench.phone.host.tools.calls, hasLength(1));
    });

    test('of somebody else is only asked on the phone', () async {
      final bench = await openWithLight();
      bench.phone.model.calls('flash');
      await bench.channel.receive('Light!');
      final opened = await bench.phone.next<PromptOpened>();
      await pumpEventQueue();
      expect(bench.channel.questions, isEmpty);
      expect(bench.texts, isEmpty);
      // The refusal does not tell whether something waits.
      await bench.channel.receive('/approve');
      await bench.sent(1);
      expect(bench.texts.single, 'You may not do that here.');
      expect(bench.phone.runtime.interactions.open(), hasLength(1));
      await bench.phone.runtime.interactions.approve(
        opened.prompt.id,
        ApprovalChoice.deny,
        by: Principal.owner,
      );
    });

    test(
      'cannot be answered from another chat, or with an invented value',
      () async {
        final bench = await openWithLight();
        bench.phone.model.calls('flash');
        await bench.channel.receive('Light!', from: 'me');
        await bench.until(() => bench.channel.questions.isNotEmpty);
        await bench.channel.press('Allow once');
        await bench.channel.press('Allow once', from: 'me', group: 'g');
        await bench.channel.deliver(
          ButtonPressed(
            id: 'forged',
            chat: FakeChannel.chat(from: 'me'),
            sender: const SenderRef(id: 'me'),
            at: DateTime.now().toUtc(),
            value: 'once',
          ),
        );
        await pumpEventQueue();
        expect(bench.phone.host.tools.calls, isEmpty);
        expect(bench.phone.runtime.interactions.open(), hasLength(1));
      },
    );

    test('cannot be given by somebody who is no longer an owner', () async {
      final bench = await openWithLight();
      bench.phone.model.calls('flash');
      await bench.channel.receive('Light!', from: 'me');
      await bench.until(() => bench.channel.questions.isNotEmpty);
      await bench.hub.configure(
        'telegram',
        settings: {
          'owners': <Object?>[],
          'allow_from': ['me'],
        },
      );
      await bench.channel.press('Allow once', from: 'me');
      await pumpEventQueue();
      expect(bench.phone.host.tools.calls, isEmpty);
    });

    test('answered on the phone is closed in the chat', () async {
      final bench = await openWithLight();
      bench.phone.model.calls('flash');
      await bench.channel.receive('Light!', from: 'me');
      final opened = await bench.phone.next<PromptOpened>();
      await bench.until(() => bench.channel.questions.isNotEmpty);
      await bench.phone.runtime.interactions.approve(
        opened.prompt.id,
        ApprovalChoice.deny,
        by: Principal.owner,
      );
      await bench.until(
        () => bench.channel.questions.single.closedWith != null,
      );
      expect(
        bench.channel.questions.single.closedWith,
        endsWith('Not allowed.'),
      );
    });

    test('works with text where there are no buttons', () async {
      final bench = await openWithLight(hasButtons: false);
      bench.phone.model
        ..calls('flash')
        ..says('It is on.');
      await bench.channel.receive('Light!', from: 'me');
      await bench.sent(1);
      expect(bench.texts.single, contains('Answer with yes or no.'));
      await bench.channel.receive('/approve', from: 'me');
      await bench.sent(3);
      expect(bench.texts.skip(1).toSet(), {
        startsWith('Allowed: '),
        'It is on.',
      });
      await bench.channel.receive('/approve', from: 'me');
      await bench.sent(4);
      expect(bench.texts.last, 'Nothing waits for your permission.');
    });

    test('falls back to text when the buttons fail', () async {
      final bench = await openWithLight();
      bench.channel.onAsk = () async =>
          throw const ChannelProblem.passing('no buttons today');
      bench.phone.model.calls('flash');
      await bench.channel.receive('Light!', from: 'me');
      await bench.sent(1);
      expect(bench.texts.single, contains('Answer with yes or no.'));
      await bench.channel.receive('/deny', from: 'me');
      final settled = await bench.phone.next<PromptSettled>();
      expect(settled.choice, ApprovalChoice.deny);
    });

    test('that may have been asked with buttons can use them', () async {
      final bench = await openWithLight();
      bench.channel.onAsk = () async =>
          throw const ChannelProblem.passing('no answer from the service');
      bench.phone.model.calls('flash');
      await bench.channel.receive('Light!', from: 'me');
      await bench.sent(1);
      await bench.channel.press('Don’t allow', from: 'me');
      final settled = await bench.phone.next<PromptSettled>();
      expect(settled.choice, ApprovalChoice.deny);
      expect(bench.channel.questions.single.closedWith, isNull);
    });

    test('is not given by an answer from before it was asked', () async {
      final bench = await openWithLight(hasButtons: false);
      bench.phone.model.calls('flash');
      await bench.channel.receive('Light!', from: 'me');
      await bench.sent(1);
      // It was meant for a request that is over, and waited on the service.
      await bench.channel.receive(
        '/approve',
        from: 'me',
        at: DateTime.now().toUtc().subtract(const Duration(minutes: 10)),
      );
      await bench.sent(2);
      expect(bench.texts.last, 'Nothing waits for your permission.');
      expect(bench.phone.runtime.interactions.open(), hasLength(1));
    });

    test('comes too late when its time ran out in a sleep', () async {
      final clock = ShiftedClock();
      final bench = await openWithLight(hasButtons: false, clock: clock);
      bench.phone.model.calls('flash');
      await bench.channel.receive('Light!', from: 'me');
      await bench.sent(1);
      clock.offset = const Duration(hours: 1);
      await bench.channel.receive('/approve', from: 'me', at: clock.now());
      await bench.until(() => bench.texts.contains('It is too late for that.'));
      expect(bench.phone.host.tools.calls, isEmpty);
    });

    test('is asked once the channel is back', () async {
      final bench = await openWithLight();
      final gate = bench.phone.model.waits(then: '');
      bench.phone.model.calls('flash');
      await bench.channel.receive('Light!', from: 'me');
      await gate.reached;
      // The turn goes on while the network is away.
      bench.phone.host.status = const DeviceStatus(isOnline: false);
      final session = bench.phone.runtime.sessions.active.single;
      await bench.phone.runtime.prompts.redirect(
        session.id,
        'now',
        by: Principal.owner,
      );
      await bench.phone.next<PromptOpened>();
      await pumpEventQueue();
      expect(bench.channel.questions, isEmpty);
      bench.phone.host.status = const DeviceStatus();
      await bench.until(() => bench.channel.questions.isNotEmpty);
    });
  });
}
