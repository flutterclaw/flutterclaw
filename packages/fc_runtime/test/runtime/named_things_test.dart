import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

/// Uses apps that the user allows by name.
HostTool _screen({bool isOn = true}) => HostTool(
  descriptor: ToolDescriptor(
    name: 'screen',
    description: 'Operates apps.',
    parameters: const {'type': 'object', 'properties': <String, Object?>{}},
    toolset: screenToolset,
    risk: ToolRisk.control,
    hasUntrustedOutput: true,
    isEager: isOn,
  ),
  actionRisks: const {
    'open_app': ToolRisk.control,
    'look': ToolRisk.write,
    'send': ToolRisk.outbound,
    'pay': ToolRisk.spend,
  },
  isOwnerOnly: true,
  namingAction: 'open_app',
  note: isOn ? 'You can use apps.' : 'Using apps is off. Settings has it.',
);

void main() {
  late TestRuntime phone;

  setUp(() async {
    phone = await TestRuntime.open(
      host: FakeHost(tools: [_screen()]),
      tearDown: addTearDown,
    );
    phone.host.tools.describer = (call) async {
      final app = call.arguments['app'];
      return ToolActionSummary(
        action: 'Use $app',
        explanation: 'Sees and uses it.',
        grants: switch (call.arguments['action']) {
          'open_app' => {'open_app $app': 'using $app'},
          'send' => {'send $app ${call.arguments['to']}': 'writing there'},
          _ => const {},
        },
      );
    };
  });

  Future<CronJob> create({List<String>? toolsets}) => phone.runtime.cron.create(
    CronDraft(
      agentId: 'default',
      name: 'Greet',
      prompt: 'Greet Ana',
      schedule: const RunEvery(Duration(days: 1)),
      toolsets: toolsets,
    ),
    by: Principal.owner,
  );

  var requests = 0;
  Future<void> run(CronJob job) async {
    final cron = phone.runtime.cron;
    final run = await cron.trigger(
      job.id,
      requestId: 'r${requests++}',
      by: Principal.owner,
    );
    await phone.until(
      () =>
          cron.runs(job.id).firstWhere((it) => it.id == run.id).status !=
          'running',
    );
  }

  /// What reached the phone in one run that tries [calls].
  Future<List<Object?>> doneIn(CronJob job, List<JsonMap> calls) async {
    phone.host.tools.calls.clear();
    phone.model.requests.clear();
    for (final call in calls) {
      phone.model.calls('screen', call);
    }
    phone.model.says('Done.');
    await run(job);
    return [
      for (final call in phone.host.tools.calls)
        [
          call.arguments['action'],
          ?call.arguments['app'],
          ?call.arguments['to'],
        ].join(' '),
    ];
  }

  bool isOffered() =>
      phone.model.requests.first.tools.any((tool) => tool.name == 'screen');

  Future<ApprovalRule> name(CronJob job, String scope) =>
      phone.runtime.tools.allowInRoutine(
        job.id,
        'screen',
        only: (scope: scope, label: 'using it'),
      );

  group('a routine', () {
    test('uses the apps its owner named for it, and no others', () async {
      final job = await create(toolsets: const ['files']);
      final other = await create();
      expect(await doneIn(job, []), isEmpty);
      expect(isOffered(), isFalse);

      await name(job, 'open_app chat');
      expect(
        await doneIn(job, [
          {'action': 'open_app', 'app': 'chat'},
          {'action': 'look'},
          {'action': 'open_app', 'app': 'chat'},
          {'action': 'open_app', 'app': 'bank'},
        ]),
        ['open_app chat', 'look', 'open_app chat'],
      );
      expect(isOffered(), isTrue);
      await doneIn(other, []);
      expect(isOffered(), isFalse);
    });

    test('writes to people only where that was named too, and never '
        'pays', () async {
      final job = await create();
      await name(job, 'open_app chat');
      final calls = [
        {'action': 'send', 'app': 'chat', 'to': 'Ana'},
        {'action': 'send', 'app': 'mail', 'to': 'Ana'},
        {'action': 'pay', 'app': 'chat'},
      ];
      expect(await doneIn(job, calls), isEmpty);
      await name(job, 'send chat');
      expect(await doneIn(job, calls), ['send chat Ana']);
    });

    test('is not let into every app by a rule or a toolset', () async {
      await phone.runtime.config.patch({
        'approvals': {
          'tools': {'screen': 'allow'},
        },
      });
      final job = await create(toolsets: const ['screen']);
      await name(job, 'open_app chat');
      expect(
        await doneIn(job, [
          {'action': 'open_app', 'app': 'bank'},
        ]),
        isEmpty,
      );
    });

    test('needs a name for what it may use', () async {
      final job = await create();
      await expectLater(
        phone.runtime.tools.allowInRoutine(job.id, 'screen'),
        throwsA(isA<RuntimeRefusal>()),
      );
    });
  });

  group('the prompt', () {
    Future<String> prompt() async {
      phone.model
        ..requests.clear()
        ..says('Hello.');
      await phone.endOf(await phone.submit('Hello'));
      return phone.model.requests.first.system.stable;
    }

    test('says what the phone has to say about a tool', () async {
      expect(await prompt(), contains('- You can use apps.'));
    });

    test('and also how to switch it on', () async {
      phone.host.tools.tools
        ..clear()
        ..add(_screen(isOn: false));
      expect(await prompt(), contains('- Using apps is off. Settings has it.'));
    });

    test('nothing about Linux when it is there', () async {
      phone.host.shell = FakeShell();
      expect(await prompt(), isNot(contains('under Linux')));
    });

    test('and that Linux can be set up, as long as it is not', () async {
      phone.host.shell = FakeShell()..isReady = false;
      expect(await prompt(), contains('under Linux'));
      final agent = phone.runtime.agents.find('default')!;
      await phone.runtime.agents.save(
        agent.copyWith(disabledToolsets: {'terminal'}),
      );
      expect(await prompt(), isNot(contains('under Linux')));
    });

    test('and to call for it where the app can set it up', () async {
      phone.host.shell = FakeShell()
        ..isReady = false
        ..setup = const ShellSetup(downloadBytes: 1, installedBytes: 1);
      expect(
        await prompt(),
        allOf(contains('just call terminal'), isNot(contains('under Linux'))),
      );
    });

    test('but not to an agent that must not use it', () async {
      final agent = phone.runtime.agents.find('default')!;
      await phone.runtime.agents.save(
        agent.copyWith(disabledToolsets: {'screen'}),
      );
      expect(await prompt(), isNot(contains('You can use apps')));
    });
  });

  test('what is switched on during a conversation can be found', () async {
    final tools = phone.host.tools;
    tools.tools
      ..clear()
      ..add(_screen(isOn: false));
    phone.model.says('It is off.');
    await phone.endOf(await phone.submit('Use the chat'));
    tools.tools
      ..clear()
      ..add(_screen());
    tools.notifyChanged();
    phone.model
      ..calls('tool_search', {
        'queries': ['operate apps'],
      })
      ..says('Found.');
    await phone.endOf(await phone.submit('It is on now'));
    final found = phone.model.requests.last.messages.last.parts
        .whereType<ToolResultPart>()
        .single;
    expect((found.parts.single as TextPart).text, contains('screen'));
  });
}
