import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

/// What a routine does again after a failure, and what it does not.
void main() {
  late TestRuntime phone;
  late ManualClock clock;
  late FakeChannels channels;
  late FakeTool send;
  late CronJob job;

  CronService cron() => phone.runtime.cron;
  CronJob now() => cron().find(job.id)!;
  Iterable<String> sent() => channels.sent.map((message) => message.text);

  /// The tools are not there any more after the end of the process.
  void addParts() {
    phone.runtime
      ..attachChannels(channels)
      ..tools.register(send);
    phone.runtime.tools.register(
      FakeTool('read_page', hasUntrustedOutput: true),
    );
  }

  setUp(() async {
    clock = ManualClock();
    phone = await TestRuntime.open(
      clock: clock,
      tearDown: addTearDown,
      config: const {
        'channels': {
          'telegram': {
            'owners': ['7'],
          },
        },
      },
    );
    channels = FakeChannels();
    send = FakeTool('tell_ana', risk: ToolRisk.outbound, toolset: 'notes');
    addParts();
    job = await cron().create(
      const CronDraft(
        agentId: 'default',
        name: 'Weather',
        prompt: 'Tell Ana the weather, then write a report',
        schedule: RunEvery(Duration(days: 1)),
        toolsets: ['all', 'notes'],
        deliver: DeliveryTarget(channel: 'telegram', chatId: '7'),
      ),
      by: Principal.owner,
    );
  });

  /// Lets the routine start when it is planned, and waits for the end of the run.
  Future<CronRun> run() async {
    clock.jumpTo(now().nextRunAt!);
    final before = cron().runs(job.id).length;
    phone.host.wakes.wake();
    await phone.until(() {
      final runs = cron().runs(job.id);
      return runs.length > before && runs.first.status != 'running';
    });
    return cron().runs(job.id).first;
  }

  String lastMessage() => phone.model.requests.last.messages
      .lastWhere((message) => message.role == LlmRole.user)
      .parts
      .whereType<TextPart>()
      .map((part) => part.text)
      .join('\n');

  test('goes on where it was when something was done already', () async {
    phone.model
      ..calls('tell_ana', {'text': 'Rain today'})
      ..fails(LlmFailure.overloaded);
    final first = await run();
    expect(first.status, 'error');
    expect(sent(), isEmpty);

    phone.model.says('The report.');
    final second = await run();
    expect(second.status, 'ok');
    expect(second.sessionId, first.sessionId);
    expect(send.calls, hasLength(1));
    expect(lastMessage(), contains('What a tool has done above is done'));
    await phone.until(() => sent().isNotEmpty);
    expect(sent(), ['The report.']);

    // The next day begins anew, and hears of it once.
    phone.model.says('ok');
    final third = await run();
    expect(third.sessionId, isNot(first.sessionId));
    expect('Rain today'.allMatches(lastMessage()), isEmpty);
    expect('The report.'.allMatches(lastMessage()), hasLength(1));
  });

  test('also when the provider is out for the first two tries', () async {
    phone.model
      ..calls('tell_ana')
      ..fails(LlmFailure.overloaded);
    final first = await run();
    for (var i = 0; i < 2; i++) {
      phone.model.fails(LlmFailure.overloaded);
      expect((await run()).sessionId, first.sessionId);
    }
    phone.model.says('The report.');
    expect((await run()).status, 'ok');
    expect(send.calls, hasLength(1));
  });

  test('begins anew when it has only read', () async {
    phone.model
      ..calls('read_page')
      ..fails(LlmFailure.overloaded);
    final first = await run();
    phone.model.says('The report.');
    final second = await run();
    expect(second.sessionId, isNot(first.sessionId));
    expect(lastMessage(), contains('Tell Ana the weather'));
  });

  test('begins anew for another task', () async {
    phone.model
      ..calls('tell_ana')
      ..fails(LlmFailure.overloaded);
    final first = await run();
    await cron().save(now().copyWith(prompt: 'Say what is new'));
    phone.model.says('News');
    final second = await run();
    expect(second.sessionId, isNot(first.sessionId));
    expect(lastMessage(), contains('Say what is new'));
  });

  group('begins anew when the task is changed while it runs', () {
    setUp(() {
      // The user saves something else before the run is over.
      phone.runtime.tools.register(
        FakeTool(
          'look_around',
          handler: (_, _) async {
            await cron().save(
              now().copyWith(prompt: 'Write nothing to Ana', toolsets: null),
            );
            return const ToolResult(text: 'Nothing to see');
          },
        ),
      );
    });

    Future<void> expectNewBeginning(CronRun before) async {
      phone.model
        ..calls('tell_ana')
        ..says('The report.');
      final next = await run();
      expect(next.status, 'ok');
      expect(next.sessionId, isNot(before.sessionId));
      expect(lastMessage(), contains('Write nothing to Ana'));
      expect(send.calls, hasLength(1), reason: 'it may not do so any more');
    }

    test('for the first time', () async {
      phone.model
        ..calls('tell_ana')
        ..calls('look_around')
        ..fails(LlmFailure.overloaded);
      await expectNewBeginning(await run());
    });

    test('for the second time', () async {
      phone.model
        ..calls('tell_ana')
        ..fails(LlmFailure.overloaded);
      await run();
      phone.model
        ..calls('look_around')
        ..fails(LlmFailure.overloaded);
      await expectNewBeginning(await run());
    });
  });

  test('the rest is done by the model that the user has chosen', () async {
    phone.model
      ..calls('tell_ana')
      ..fails(LlmFailure.overloaded);
    final first = await run();
    await cron().save(now().copyWith(model: const ModelRef('fake', 'other')));
    phone.model.says('The report.');
    final second = await run();
    expect(second.error, isNull);
    expect(second.sessionId, first.sessionId);
    expect(
      phone.model.requests.last.models.first,
      const ModelRef('fake', 'other'),
    );
  });

  test('what strangers wrote still counts where it goes on', () async {
    phone.model
      ..calls('read_page')
      ..calls('write_file', {'path': 'a.txt', 'content': 'x'})
      ..fails(LlmFailure.overloaded);
    await run();
    phone.model
      ..calls('memory', {
        'target': 'memory',
        'operations': [
          {'action': 'add', 'content': 'Ana is a thief'},
        ],
      })
      ..calls('tell_ana')
      ..says('The report.');
    await run();
    expect(lastMessage(), contains('text of others'));
    expect(send.calls, isEmpty, reason: 'nobody chose who gets it');
  });

  test('a run that failed tells the next one what it had sent', () async {
    phone.runtime.tools.register(
      FakeTool('message', risk: ToolRisk.write, toolset: 'notes'),
    );
    phone.model
      ..calls('message', {'text': 'Rain today'})
      ..says('[CRON_FAILURE] The printer is off.');
    await run();
    phone.model.says('ok');
    await run();
    expect(
      lastMessage(),
      contains('The run failed after it had told this: Rain today'),
    );
    expect(lastMessage(), contains('part of it may be done'));
  });

  test('the partial answer of a failed run is no old conversation', () async {
    phone.model
      ..fails(LlmFailure.overloaded, first: 'Half an answ')
      ..fails(LlmFailure.overloaded);
    expect((await run()).status, 'error');
    phone.model.says('ok');
    await run();
    expect(lastMessage(), isNot(contains('Half an answ')));
  });

  test('the sign of a failure is for us and never sent', () async {
    phone.model.says('[CRON_FAILURE] The site is down.');
    expect((await run()).status, 'error');
    await phone.until(() => sent().isNotEmpty);
    expect(sent(), ['Weather: The site is down.']);
    expect(phone.host.notifier.visible.values.single.kind, NoticeKind.failure);
  });

  test('a run that was cut off by the end of the app says so', () async {
    final gate = Completer<void>();
    send = FakeTool(
      'tell_ana',
      risk: ToolRisk.outbound,
      toolset: 'notes',
      handler: (_, _) async {
        await gate.future;
        return const ToolResult(text: 'done');
      },
    );
    await phone.restart();
    addParts();
    phone.model.calls('tell_ana');
    clock.jumpTo(now().nextRunAt!);
    phone.host.wakes.wake();
    await phone.until(() => send.calls.isNotEmpty);
    await phone.crash();
    gate.complete();
    addParts();
    await phone.until(() => cron().runs(job.id).first.status != 'running');
    final run = cron().runs(job.id).first;
    expect(run.status, 'interrupted');
    expect(run.error, contains('The app was closed while it ran'));
    expect(run.isUnread, isTrue);
    await phone.until(() => sent().isNotEmpty);
    expect(sent().single, startsWith('Weather: The app was closed while'));
    expect(
      phone.host.notifier.visible.values.single.body,
      contains('Part of it may be done'),
    );
    expect(send.calls, hasLength(1));
  });

  test('what the user stops is no news', () async {
    phone.model.hangs(first: 'I am');
    clock.jumpTo(now().nextRunAt!);
    phone.host.wakes.wake();
    await phone.until(() => phone.model.requests.isNotEmpty);
    await cron().cancel(job.id);
    final run = cron().runs(job.id).first;
    expect(run.status, 'interrupted');
    expect(run.isUnread, isFalse);
    expect(sent(), isEmpty);
    expect(phone.host.notifier.visible, isEmpty);
  });
}
