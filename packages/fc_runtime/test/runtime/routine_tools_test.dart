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
}
