import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

HostTool _tool(String name, ToolRisk risk, {String? namingAction}) => HostTool(
  descriptor: ToolDescriptor(
    name: name,
    description: 'Reads something.',
    parameters: const {'type': 'object', 'properties': <String, Object?>{}},
    toolset: 'personal',
    risk: risk,
    isEager: true,
  ),
  namingAction: namingAction,
);

/// What an agent names for its routine in the words it knows, and what the
/// routine may do then.
void main() {
  late TestRuntime phone;

  setUp(() async {
    phone = await TestRuntime.open(
      host: FakeHost(
        tools: [
          _tool('calendar', ToolRisk.readPrivate),
          _tool('health', ToolRisk.readPrivate),
          _tool('weather', ToolRisk.read),
          _tool('screen', ToolRisk.control, namingAction: 'allow_apps'),
        ],
      ),
      tearDown: addTearDown,
    );
  });

  CronService cron() => phone.runtime.cron;
  Set<String> allowed() => {
    for (final rule in phone.runtime.tools.rules()) rule.toolName,
  };

  /// The call of the agent, which the user agrees to. What the card says, or
  /// null when there is none, and what the agent reads.
  Future<({String? card, String answer})> manage(JsonMap arguments) async {
    phone.events.clear();
    phone.model.calls('cronjob_manage', arguments);
    final admission = await phone.submit('Look at my calendar every morning');
    final next = await phone.next<RuntimeEvent>(
      (event) => event is PromptOpened || event is ToolCompleted,
    );
    phone.model.says('ok');
    String? card;
    if (next is PromptOpened) {
      card = (next.prompt as ApprovalPrompt).action;
      await phone.runtime.interactions.approve(
        next.prompt.id,
        ApprovalChoice.once,
        by: Principal.owner,
      );
    }
    await phone.endOf(admission);
    final answers = [
      for (final message in phone.model.requests.last.messages)
        for (final part in message.parts)
          if (part is ToolResultPart)
            part.parts.whereType<TextPart>().map((part) => part.text).join(),
    ];
    return (card: card, answer: answers.last);
  }

  Future<({String? card, String answer})> create(List<String> names) => manage({
    'action': 'create',
    'schedule': 'every day at 8am',
    'prompt': 'Tell me what is in my calendar',
    'enabled_toolsets': names,
  });

  var requests = 0;

  /// Whether a run of [job] gets as far as using [tool].
  Future<bool> uses(CronJob job, String tool) async {
    phone.host.tools.calls.clear();
    phone.model
      ..calls(tool)
      ..says('Done');
    final run = await cron().trigger(
      job.id,
      requestId: 'r${requests++}',
      by: Principal.owner,
    );
    await phone.until(
      () =>
          cron().runs(job.id).firstWhere((it) => it.id == run.id).status !=
          'running',
    );
    return phone.host.tools.calls.isNotEmpty;
  }

  test('a tool by its name is a permission for that tool alone', () async {
    final (:card, answer: _) = await create(['calendar']);
    expect(card, contains('May use without asking: calendar'));
    final job = cron().jobs().single;
    expect(job.toolsets, ['all', 'calendar']);
    expect(allowed(), {'calendar'});
    expect(await uses(job, 'calendar'), isTrue);
    expect(await uses(job, 'health'), isFalse);
  });

  test('it holds after a restart, and when a part of it is changed', () async {
    await create(['Calendar ']);
    final id = cron().jobs().single.id;
    await phone.restart();
    await cron().save(cron().find(id)!.copyWith(name: 'Morning'));
    expect(allowed(), {'calendar'});
    expect(await uses(cron().find(id)!, 'calendar'), isTrue);
  });

  test('a routine that names a tool already gets it at the start', () async {
    await cron().create(
      const CronDraft(
        agentId: 'default',
        prompt: 'Tell me what is in my calendar',
        schedule: RunEvery(Duration(days: 1)),
        toolsets: ['all', 'calendar'],
      ),
      by: Principal.owner,
    );
    for (final rule in phone.runtime.tools.rules()) {
      await phone.runtime.tools.removeRule(rule.id);
    }
    expect(await uses(cron().jobs().single, 'calendar'), isFalse);
    // The user took it away, and only they give it back.
    await phone.restart();
    expect(allowed(), isEmpty);
    final (:card, answer: _) = await manage({
      'action': 'update',
      'job_id': cron().jobs().single.id,
      'enabled_toolsets': ['all', 'calendar'],
    });
    expect(card, contains('May use without asking: calendar'));
    expect(allowed(), {'calendar'});
    expect(await uses(cron().jobs().single, 'calendar'), isTrue);
  });

  test('a card for a new task does not name what was taken away', () async {
    await create(['calendar', 'health']);
    final job = cron().jobs().single;
    await phone.runtime.tools.removeRule(
      phone.runtime.tools
          .rules()
          .singleWhere((rule) => rule.toolName == 'health')
          .id,
    );
    final (:card, answer: _) = await manage({
      'action': 'update',
      'job_id': job.id,
      'prompt': 'Tell me what comes tomorrow',
    });
    expect(card!.split('\n'), contains('May use without asking: calendar'));
    expect(allowed(), {'calendar'});
  });

  test(
    'a name that means nothing is refused before the user is asked',
    () async {
      final (:card, :answer) = await create(['calender']);
      expect(card, isNull);
      expect(answer, contains('calender'));
      expect(answer, contains('calendar'));
      expect(answer, contains('messaging'));
      expect(cron().jobs(), isEmpty);
    },
  );

  test('apps are named in their own way', () async {
    final (:card, :answer) = await create(['screen']);
    expect(card, isNull);
    expect(answer, contains('apps'));
    expect(cron().jobs(), isEmpty);
  });

  test('a tool that needs no permission is no question', () async {
    final (:card, answer: _) = await create(['weather']);
    expect(card, isNull);
    final job = cron().jobs().single;
    expect(job.toolsets, isNull);
    expect(await uses(job, 'weather'), isTrue);
  });

  test('a service goes by the name the user gave it', () async {
    await phone.runtime.config.patch({
      'mcp_servers': {
        'notion_1': {
          'url': 'https://notion.test/mcp',
          'title': 'My notes',
          'enabled': false,
        },
      },
    });
    final (:card, answer: _) = await create(['my notes']);
    expect(card, contains('May use without asking: My notes'));
    expect(cron().jobs().single.toolsets, ['all', 'mcp-notion_1']);
  });

  test('nobody is asked about a task that loses what was not read', () async {
    final job = await cron().create(
      CronDraft(
        agentId: 'default',
        prompt: 'Look at the news of today. ' * 20,
        schedule: const RunEvery(Duration(days: 1)),
      ),
      by: Principal.owner,
    );
    final (:card, :answer) = await manage({
      'action': 'update',
      'job_id': job.id,
      'prompt': 'Add the weather.',
      'enabled_toolsets': ['calendar'],
    });
    expect(card, isNull);
    expect(answer, contains('prompt_id'));
    expect(cron().find(job.id)!.prompt, job.prompt);
  });

  group('a permission that was forgotten', () {
    late FakeChannels channels;

    setUp(() async {
      phone.runtime.attachChannels(channels = FakeChannels());
      await phone.runtime.config.patch({
        'channels': {
          'telegram': {
            'owners': ['7'],
          },
        },
      });
    });

    test('is named when the routine is made, if the task needs it', () async {
      final (:card, :answer) = await manage({
        'action': 'create',
        'schedule': 'every day at 8am',
        'prompt': 'Tell me what is in my Calendar',
      });
      expect(card, isNull);
      expect(answer, contains('may not use calendar yet'));
      expect(answer, contains('enabled_toolsets ["calendar"]'));
      final id = cron().jobs().single.id;
      final changed = await manage({
        'action': 'update',
        'job_id': id,
        'enabled_toolsets': ['calendar'],
      });
      expect(changed.answer, isNot(contains('may not use')));
    });

    test('also when the agent has just used it in this chat', () async {
      phone.model
        ..calls('health')
        ..says('You slept well.');
      final asked = await phone.submit('How did I sleep?');
      await phone.runtime.interactions.approve(
        (await phone.next<PromptOpened>()).prompt.id,
        ApprovalChoice.once,
        by: Principal.owner,
      );
      await phone.endOf(asked);
      final (card: _, :answer) = await manage({
        'action': 'create',
        'schedule': 'every day at 8am',
        'prompt': 'Say how I slept',
      });
      expect(answer, contains('may not use health yet'));
    });

    Future<void> runOnce(CronJob job, {List<String> tools = const []}) async {
      tools.forEach(phone.model.calls);
      phone.model.says('I could not look.');
      final run = await cron().trigger(
        job.id,
        requestId: 'x${requests++}',
        by: Principal.owner,
      );
      await phone.until(
        () =>
            cron().runs(job.id).firstWhere((it) => it.id == run.id).status !=
            'running',
      );
      await phone.until(() => phone.runtime.deliveries.open.isEmpty);
    }

    Future<CronJob> day() => cron().create(
      const CronDraft(
        agentId: 'default',
        name: 'Day',
        prompt: 'Tell me what comes',
        schedule: RunEvery(Duration(days: 1)),
        deliver: DeliveryTarget(channel: 'telegram', chatId: '7'),
      ),
      by: Principal.owner,
    );
    Iterable<String> sent() => channels.sent.map((message) => message.text);

    test('is told once, with the way to allow it', () async {
      final job = await day();
      await runOnce(job, tools: ['calendar']);
      expect(sent().last, startsWith('Day needs your OK to use: calendar.'));
      final notice = phone.host.notifier.visible['cron-${job.id}#missing']!;
      expect(notice.body, startsWith('It needs your OK to use: calendar.'));
      expect(notice.sessionId, isNull, reason: 'it opens the routine');

      await runOnce(job, tools: ['calendar']);
      expect(sent().where((text) => text.contains('needs your OK')).length, 1);
      await runOnce(job, tools: ['calendar', 'health']);
      expect(sent().last, startsWith('Day needs your OK to use: health data.'));
    });

    test('is nothing that the user has taken away', () async {
      final job = await day();
      await cron().save(
        cron().find(job.id)!.copyWith(toolsets: ['all', 'calendar']),
      );
      await phone.runtime.tools.removeRule(
        phone.runtime.tools.rules().single.id,
      );
      await runOnce(job, tools: ['calendar']);
      expect(sent(), ['I could not look.']);
    });

    test('is not asked for when a stranger may want it', () async {
      phone.runtime.tools.register(
        FakeTool('read_page', hasUntrustedOutput: true),
      );
      final job = await day();
      await runOnce(job, tools: ['read_page', 'calendar']);
      expect(sent(), ['I could not look.']);
      expect(
        phone.host.notifier.visible.keys,
        isNot(contains('cron-${job.id}#missing')),
      );
    });
  });
}
