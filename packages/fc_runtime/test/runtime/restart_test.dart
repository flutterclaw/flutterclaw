import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/local_runtime.dart' show kernelOf;
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

const DeliveryTarget _chat = DeliveryTarget(channel: 'telegram', chatId: '7');
const Principal _ana = Principal(
  id: 'telegram:7',
  surface: Surface.directMessage,
  label: 'Ana',
);

void main() {
  late ManualClock clock;
  late TestRuntime phone;
  late FakeChannels channels;

  setUp(() async {
    clock = ManualClock(DateTime.utc(2027, 1, 4, 12));
    phone = await TestRuntime.open(tearDown: addTearDown, clock: clock);
    channels = FakeChannels();
  });

  Iterable<String> sent() => channels.sent.map((message) => message.text);

  Admission admissionOf(Admission admission) =>
      phone.runtime.prompts.find(admission.id)!;

  group('a routine', () {
    test('runs when the phone wakes and sends its result', () async {
      phone.runtime.attachChannels(channels);
      final job = await phone.runtime.cron.create(
        CronDraft(
          agentId: 'default',
          prompt: 'Will it rain?',
          schedule: RunOnce(clock.now().add(const Duration(hours: 8))),
          deliver: _chat,
        ),
        by: Principal.owner,
      );
      expect(phone.host.wakes.at, job.nextRunAt);
      phone.host.wakes.wake();
      await pumpEventQueue();
      expect(phone.model.requests, isEmpty);

      phone.model.says('Take an umbrella.');
      clock.advance(const Duration(hours: 8));
      phone.host.wakes.wake();
      await phone.until(() => channels.sent.isNotEmpty);
      expect(sent().single, contains('Take an umbrella.'));
      expect(channels.sent.single.target.chatId, '7');
      final run = phone.runtime.cron.runs(job.id).single;
      expect(run.status, 'ok');
      expect(phone.host.leases.held, isEmpty);
    });

    test('that was due while the app was dead runs once after the '
        'start', () async {
      await phone.runtime.cron.create(
        CronDraft(
          agentId: 'default',
          prompt: 'Will it rain?',
          schedule: RunOnce(clock.now().add(const Duration(minutes: 5))),
        ),
        by: Principal.owner,
      );
      phone.model.says('No.');
      clock.advance(const Duration(minutes: 6));
      await phone.restart();
      await phone.next<TurnCompleted>();
      await phone.restart();
      await pumpEventQueue();
      expect(phone.model.requests, hasLength(1));
    });

    test('killed while it runs is finished by the next process', () async {
      final job = await phone.runtime.cron.create(
        CronDraft(
          agentId: 'default',
          prompt: 'Will it rain?',
          schedule: RunOnce(clock.now().add(const Duration(minutes: 5))),
          deliver: _chat,
        ),
        by: Principal.owner,
      );
      final gate = phone.model.waits(first: 'It ');
      phone.model.otherwise = ScriptedModel.saying('It will.');
      clock.advance(const Duration(minutes: 5));
      phone.host.wakes.wake();
      await gate.reached;
      await phone.crash();
      phone.runtime.attachChannels(channels);
      await phone.until(() => channels.sent.isNotEmpty);
      await pumpEventQueue();
      expect(sent(), hasLength(1));
      expect(phone.runtime.cron.runs(job.id), hasLength(1));
    });
  });

  group('a turn', () {
    test('killed while the model talks is taken up again', () async {
      final gate = phone.model.waits(first: 'The answer ');
      final admission = await phone.submit('Why?');
      await gate.reached;
      phone.model.says('The answer is 42.');
      await phone.crash();
      final end = await phone.endOf(admission);
      expect(end.status, TurnStatus.complete);
      expect(phone.transcript().first, 'user: Why?');
      expect(phone.transcript().last, 'assistant: The answer is 42.');
      expect(
        phone.transcript().where((line) => line.startsWith('user')),
        hasLength(1),
      );
    });

    test('keeps the prompts that wait behind it', () async {
      final gate = phone.model.waits();
      await phone.submit('One');
      await gate.reached;
      final second = await phone.submit('Two');
      phone.model
        ..says('First.')
        ..says('Second.');
      await phone.crash();
      await phone.endOf(second);
      expect(phone.transcript(), [
        'user: One',
        'assistant: First.',
        'user: Two',
        'assistant: Second.',
      ]);
    });

    test('killed in a tool that only reads goes on by itself', () async {
      final started = Completer<void>();
      phone.runtime.tools.register(
        FakeTool(
          'look',
          handler: (_, context) {
            started.complete();
            return context.cancel.race(Completer<ToolResult>().future);
          },
        ),
      );
      phone.model.calls('look');
      final admission = await phone.submit('Look');
      await started.future;
      phone.model.says('I could not look.');
      await phone.crash();
      await phone.endOf(admission);
      expect(phone.transcript().last, 'assistant: I could not look.');
      // The model is told instead of being left with a call without a result.
      expect(
        phone.model.requests.last.messages.where(
          (message) => message.role == LlmRole.tool,
        ),
        hasLength(1),
      );
    });

    test('killed in a tool with effects asks the user', () async {
      final started = Completer<void>();
      phone.runtime.tools.register(
        FakeTool(
          'send_mail',
          risk: ToolRisk.outbound,
          handler: (_, context) {
            started.complete();
            return context.cancel.race(Completer<ToolResult>().future);
          },
        ),
      );
      phone.model.calls('send_mail');
      final admission = await phone.submit('Write to Ben');
      final opened = await phone.next<PromptOpened>();
      await phone.runtime.interactions.approve(
        opened.prompt.id,
        ApprovalChoice.once,
        by: Principal.owner,
      );
      await started.future;
      await phone.crash();
      await pumpEventQueue();
      expect(phone.model.requests, hasLength(1));
      expect(admissionOf(admission).status, AdmissionStatus.unknown);

      phone.model.says('It may have been sent.');
      await phone.runtime.prompts.resolveUnknown(admission.id, retry: true);
      await phone.endOf(admission);
      expect(phone.transcript().last, 'assistant: It may have been sent.');
    });

    test('does not begin a call it cannot remember', () async {
      final write = FakeTool('note', risk: ToolRisk.write);
      phone.runtime.tools.register(write);
      phone.model
        ..calls('tool_call', {
          'calls': [
            for (final text in ['a', 'b'])
              {
                'name': 'note',
                'arguments': {'text': text},
              },
          ],
        })
        ..says('That did not work.');
      kernelOf(phone.runtime).store.execute(
        'CREATE TRIGGER full BEFORE INSERT ON tool_starts '
        "BEGIN SELECT RAISE(ABORT, 'full'); END",
      );
      final end = await phone.ask('Write both down');
      expect(end.text, 'That did not work.');
      // After a crash it would be made once more.
      expect(write.calls, isEmpty);
    });

    test('killed while it waits for an approval goes on without it', () async {
      phone.runtime.tools.register(
        FakeTool('send_mail', risk: ToolRisk.outbound),
      );
      phone.model.calls('send_mail');
      final admission = await phone.submit('Write to Ben');
      await phone.next<PromptOpened>();
      phone.model.says('Shall I?');
      await phone.crash();
      // Nothing was sent, so nobody has to decide about it.
      await phone.endOf(admission);
      expect(phone.runtime.interactions.open(), isEmpty);
      expect(phone.transcript().last, 'assistant: Shall I?');
    });
  });

  group('a message', () {
    test('waits until its channel is there, also in the next '
        'process', () async {
      channels.isOnline = false;
      phone.runtime.attachChannels(channels);
      phone.model.says('Hello Ana.');
      await phone.ask('Hi', by: _ana, deliver: _chat);
      await pumpEventQueue();
      expect(channels.sent, isEmpty);

      await phone.crash();
      phone.runtime.attachChannels(channels);
      await pumpEventQueue();
      expect(channels.sent, isEmpty);
      channels.isOnline = true;
      await phone.until(() => channels.sent.isNotEmpty);
      expect(sent(), ['Hello Ana.']);

      await phone.restart();
      phone.runtime.attachChannels(FakeChannels()..onSend = _neverAgain);
      await pumpEventQueue();
    });

    test('that may have gone out is never sent twice', () async {
      final started = Completer<void>();
      channels.onSend = (_, cancel) {
        started.complete();
        return cancel.race(Completer<SendOutcome>().future);
      };
      phone.runtime.attachChannels(channels);
      phone.model.says('Hello Ana.');
      await phone.ask('Hi', by: _ana, deliver: _chat);
      await started.future;
      await phone.crash();
      final after = FakeChannels();
      phone.runtime.attachChannels(after);
      await pumpEventQueue();
      expect(after.sent, isEmpty);
      expect(
        phone.runtime.deliveries.open.single.status,
        DeliveryStatus.unknown,
      );
    });
  });
}

Future<SendOutcome> _neverAgain(OutgoingMessage message, CancelToken cancel) =>
    fail('Sent twice: ${message.text}');
