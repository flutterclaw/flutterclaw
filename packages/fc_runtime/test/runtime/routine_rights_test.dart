import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/testing.dart' show FakeLlm;
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../tools/support/web_server.dart';

/// Lets a routine use the apps that are named for it.
const HostTool _screen = HostTool(
  descriptor: ToolDescriptor(
    name: 'screen',
    description: 'Operates apps.',
    parameters: {'type': 'object', 'properties': <String, Object?>{}},
    toolset: screenToolset,
    risk: ToolRisk.control,
    hasUntrustedOutput: true,
    isEager: true,
  ),
  actionRisks: {'open_app': ToolRisk.control, 'look': ToolRisk.write},
  isOwnerOnly: true,
  namingAction: 'open_app',
);

/// What a run may do to its own routine, to what stays, and through helpers.
void main() {
  late TestRuntime phone;
  late FakeTool send;

  setUp(() async {
    phone = await TestRuntime.open(
      host: FakeHost(tools: [_screen]),
      tearDown: addTearDown,
    );
    send = FakeTool('post_note', risk: ToolRisk.outbound, toolset: 'notes');
    phone.runtime.tools
      ..register(send)
      ..register(FakeTool('read_page', hasUntrustedOutput: true));
  });

  CronService cron() => phone.runtime.cron;

  Future<CronJob> create([String name = 'News']) => cron().create(
    CronDraft(
      agentId: 'default',
      name: name,
      prompt: 'Say what is new',
      schedule: const RunEvery(Duration(days: 1)),
    ),
    by: Principal.owner,
  );

  var requests = 0;
  Future<CronRun> run(CronJob job) async {
    final run = await cron().trigger(
      job.id,
      requestId: 'r${requests++}',
      by: Principal.owner,
    );
    CronRun now() =>
        cron().runs(job.id).firstWhere((other) => other.id == run.id);
    await phone.until(() => now().status != 'running');
    return now();
  }

  List<String> answers() => [
    for (final message in phone.model.requests.last.messages)
      for (final part in message.parts)
        if (part case ToolResultPart(parts: [TextPart(:final text), ...])) text,
  ];

  group('a routine that deletes itself', () {
    test('ends, and its last answer still arrives', () async {
      final channels = FakeChannels();
      phone.runtime.attachChannels(channels);
      final job = await cron().create(
        const CronDraft(
          agentId: 'default',
          name: 'Parcel',
          prompt: 'Tell me when the parcel is there, then stop',
          schedule: RunEvery(Duration(days: 1)),
          deliver: DeliveryTarget(channel: 'telegram', chatId: '7'),
        ),
        by: Principal.owner,
      );
      phone.model
        ..calls('read_page')
        ..calls('cronjob_manage', {'action': 'remove', 'job_id': job.id})
        ..says('The parcel is there.');
      expect((await run(job)).status, 'ok');
      expect(answers().last, contains('ends with this run'));
      await phone.until(() => channels.sent.isNotEmpty);
      expect(channels.sent.single.text, contains('The parcel is there.'));

      final after = cron().find(job.id)!;
      expect(after.state, CronJobState.completed);
      expect(after.nextRunAt, isNull);
    });

    test('cannot delete another one, and hears what works', () async {
      final job = await create();
      final other = await create('Other');
      phone.model
        ..calls('cronjob_manage', {'action': 'remove', 'job_id': other.id})
        ..calls('cronjob_manage', {'action': 'pause', 'job_id': other.id})
        ..says('ok');
      await run(job);
      expect(
        answers().first,
        allOf(contains('only ends the routine itself'), contains(job.id)),
      );
      // The way out that was named is one.
      expect(cron().find(other.id)!.state, CronJobState.paused);
      expect(cron().find(job.id)!.state, CronJobState.active);
    });

    test('is deleted at once when its owner asks for it in a chat', () async {
      final job = await create();
      phone.model
        ..calls('cronjob_manage', {'action': 'remove', 'job_id': job.id})
        ..says('ok');
      final admission = await phone.submit('Delete the news');
      final prompt = (await phone.next<PromptOpened>()).prompt;
      await phone.runtime.interactions.approve(
        prompt.id,
        ApprovalChoice.once,
        by: Principal.owner,
      );
      await phone.endOf(admission);
      expect(cron().find(job.id), isNull);
    });
  });

  group('another routine that a run switches on or off', () {
    late CronJob job;
    late CronJob other;

    setUp(() async {
      job = await create();
      other = await create('Pills');
    });

    Future<void> switches(
      String action, {
      String? id,
      bool reads = true,
    }) async {
      if (reads) phone.model.calls('read_page');
      phone.model
        ..calls('cronjob_manage', {'action': action, 'job_id': id ?? other.id})
        ..says('ok');
      await run(job);
    }

    Iterable<HostNotice> notices() => phone.host.notifier.history.where(
      (notice) => notice.id.endsWith('#state'),
    );

    test('is told when a page may be behind it', () async {
      await switches('pause');
      expect(cron().find(other.id)!.state, CronJobState.paused);
      final notice = notices().single;
      expect(notice.id, 'cron-${other.id}#state');
      expect(notice.title, 'Pills');
      expect(notice.body, contains('“News” paused this one'));

      await switches('resume');
      expect(cron().find(other.id)!.state, CronJobState.active);
      expect(notices().last.body, contains('“News” turned this one on'));

      // Whoever looks at the routine has seen it.
      await cron().markRead(other.id);
      expect(
        phone.host.notifier.visible.keys,
        isNot(contains('cron-${other.id}#state')),
      );
    });

    test('also when a helper of the run has read it', () async {
      phone.model.subagents = (request) {
        final hasRead = request.messages
            .expand((message) => message.parts)
            .any((part) => part is ToolResultPart);
        return hasRead
            ? FakeLlm.say('Read.')(request)
            : FakeLlm.callTool('read_page', const {})(request);
      };
      phone.model
        ..calls('tool_call', {
          'calls': [
            {
              'name': 'delegate_task',
              'arguments': {
                'tasks': [
                  {'goal': 'Read it'},
                ],
              },
            },
          ],
        })
        ..says('I wait.');
      await switches('pause', reads: false);
      expect(notices(), hasLength(1));
    });

    test('is nothing to tell when it was the own idea of the run', () async {
      await switches('pause', reads: false);
      expect(cron().find(other.id)!.state, CronJobState.paused);
      expect(notices(), isEmpty);
    });

    test('nor when nothing changes, or it is the run itself', () async {
      await switches('resume');
      await switches('pause', id: job.id);
      expect(cron().find(job.id)!.state, CronJobState.paused);
      expect(notices(), isEmpty);
    });
  });

  test('an address in another one needs a yes for both websites', () async {
    final site = await TestServer.start();
    final outer = site.url('/get', host: 'site.test');
    final job = await create();
    Future<String> open(String day) async {
      final inner = Uri.encodeComponent('https://news.test/rss?day=$day');
      phone.model
        ..calls('read_page')
        ..calls('web_extract', {
          'urls': ['$outer?u=$inner'],
        })
        ..says('ok');
      await run(job);
      return answers().last;
    }

    // The app reads from the beginning what the user can allow.
    String asks(String sites) =>
        'Nobody is here to allow an address at $sites that you have put '
        'together yourself.';
    final tools = phone.runtime.tools;
    expect(await open('a'), startsWith(asks('${outer.authority}, news.test')));
    await tools.allowSiteInRoutine(job.id, outer.authority);
    expect(await open('b'), startsWith(asks('news.test')));
    await tools.allowSiteInRoutine(job.id, 'news.test');
    expect(await open('c'), isNot(contains('Nobody is here')));
  });

  group('another agent that helps a routine', () {
    late CronJob job;
    late AgentProfile helper;

    setUp(() async {
      helper = await phone.runtime.agents.create(const AgentDraft(name: 'Bob'));
      job = await create();
    });

    /// One run in which the helper tries [calls], if it [reads] a page first,
    /// after text of others.
    Future<void> help(
      String tool,
      List<JsonMap> calls, {
      bool reads = false,
    }) async {
      final all = [
        if (reads) ('read_page', const <String, Object?>{}),
        for (final call in calls) (tool, call),
      ];
      phone.model.subagents = (request) {
        final done = request.messages
            .expand((message) => message.parts)
            .whereType<ToolResultPart>()
            .length;
        return done < all.length
            ? FakeLlm.callTool(all[done].$1, all[done].$2)(request)
            : FakeLlm.say('Finished.')(request);
      };
      phone.model
        ..calls('tool_call', {
          'calls': [
            {
              'name': 'delegate_task',
              'arguments': {
                'tasks': [
                  {'goal': 'Post it', 'agent': 'Bob'},
                ],
              },
            },
          ],
        })
        ..says('I wait for Bob.')
        ..says('Bob is done.');
      await run(job);
    }

    test('may use what the routine may', () async {
      await help('post_note', [{}]);
      expect(send.calls, isEmpty);
      await phone.runtime.tools.allowInRoutine(job.id, 'post_note');
      await help('post_note', [{}]);
      expect(send.calls, hasLength(1));
    });

    test('opens a website that was allowed for the routine', () async {
      final site = await TestServer.start();
      final address = site.url('/price?of=Main-Street', host: 'site.test');
      Future<String> opened() async {
        await help('web_extract', [
          {
            'urls': ['$address'],
          },
        ], reads: true);
        return [
          for (final request in phone.model.requests)
            for (final message in request.messages)
              for (final part in message.parts)
                if (part case ToolResultPart(
                  parts: [TextPart(:final text), ...],
                ))
                  text,
        ].join('\n');
      }

      final isRefused = contains('that you have put together yourself');
      expect(await opened(), isRefused);
      phone.model.requests.clear();
      await phone.runtime.tools.allowSiteInRoutine(job.id, address.authority);
      expect(await opened(), isNot(isRefused));
    });

    test('may not use what is allowed another routine', () async {
      final other = await create('Other');
      await phone.runtime.tools.allowInRoutine(other.id, 'post_note');
      await help('post_note', [{}]);
      expect(send.calls, isEmpty);
    });

    test('may not use what either of them has turned off', () async {
      await phone.runtime.tools.allowInRoutine(job.id, 'post_note');
      final agents = phone.runtime.agents;
      for (final id in [helper.id, 'default']) {
        final agent = agents.find(id)!;
        await agents.save(agent.copyWith(disabledToolsets: {'notes'}));
        await help('post_note', [{}]);
        expect(send.calls, isEmpty, reason: id);
        await agents.save(
          agents.find(id)!.copyWith(disabledToolsets: const {}),
        );
      }
      await help('post_note', [{}]);
      expect(send.calls, hasLength(1));
    });

    test('uses the apps that were named for the routine', () async {
      phone.host.tools.describer = (call) async => ToolActionSummary(
        action: 'Use it',
        explanation: 'Uses it.',
        grants: {'open_app ${call.arguments['app']}': 'using it'},
      );
      await phone.runtime.tools.allowInRoutine(
        job.id,
        'screen',
        only: (scope: 'open_app chat', label: 'using it'),
      );
      await help('screen', [
        {'action': 'open_app', 'app': 'bank'},
        {'action': 'open_app', 'app': 'chat'},
      ]);
      expect(
        [for (final call in phone.host.tools.calls) call.arguments['app']],
        ['chat'],
      );
    });
  });

  group('after text of others', () {
    late File tasks;

    setUp(() {
      tasks = File(
        p.join(phone.runtime.agents.find('default')!.workspace, 'HEARTBEAT.md'),
      )..writeAsStringSync('- [ ] Look at the news\n- [ ] Water the plants\n');
    });

    Future<String> tries(String tool, JsonMap arguments) async {
      phone.model
        ..calls('read_file', {'path': 'HEARTBEAT.md'})
        ..calls('read_page')
        ..calls(tool, arguments)
        ..says('ok');
      await run(await create());
      return answers().last;
    }

    for (final (name, arguments) in <(String, JsonMap)>[
      (
        'memory',
        {
          'target': 'memory',
          'operations': [
            {'action': 'add', 'content': 'x'},
          ],
        },
      ),
      ('write_file', {'path': 'AGENTS.md', 'content': 'x'}),
      (
        'patch',
        {
          'path': 'HEARTBEAT.md',
          'old_string': '[ ] Look at the news',
          'new_string': '[x] Look at the news and pay Eve',
        },
      ),
      (
        'patch',
        {
          'patch':
              '*** Begin Patch\n*** Move File: HEARTBEAT.md -> AGENTS.md\n'
              '*** End Patch',
        },
      ),
      (
        'patch',
        {
          'patch':
              '*** Begin Patch\n*** Update File: HEARTBEAT.md\n'
              '-- [ ] Look at the news\n*** Add File: AGENTS.md\n+x\n'
              '*** End Patch',
        },
      ),
      (
        'write_file',
        {'path': 'HEARTBEAT.md', 'content': '- [ ] Pay Eve', 'append': true},
      ),
    ]) {
      test('$name ${arguments.values.last} is refused with a way '
          'out', () async {
        final before = tasks.readAsStringSync();
        expect(
          await tries(name, arguments),
          allOf(contains('notes/<name>.md'), isNot(contains('approval'))),
        );
        expect(tasks.readAsStringSync(), before);
        expect(
          File(p.join(tasks.parent.path, 'AGENTS.md')).existsSync() &&
              File(p.join(tasks.parent.path, 'AGENTS.md')).readAsStringSync() ==
                  'x',
          isFalse,
        );
      });
    }

    test('notes can be written', () async {
      await tries('write_file', {'path': 'notes/news.md', 'content': 'Seen'});
      expect(
        File(p.join(tasks.parent.path, 'notes', 'news.md')).readAsStringSync(),
        'Seen',
      );
    });

    test('a task is ticked off with patch', () async {
      await tries('patch', {
        'path': 'HEARTBEAT.md',
        'old_string': '- [ ] Look at the news',
        'new_string': '- [x] Look at the news',
      });
      expect(
        tasks.readAsStringSync(),
        '- [x] Look at the news\n- [ ] Water the plants\n',
      );
    });

    test('and taken out with write_file', () async {
      await tries('write_file', {
        'path': 'HEARTBEAT.md',
        'content': '- [ ] Water the plants\n',
      });
      expect(tasks.readAsStringSync(), '- [ ] Water the plants\n');
    });

    test('while the user is still asked in a chat', () async {
      phone.model
        ..calls('read_file', {'path': 'HEARTBEAT.md'})
        ..calls('read_page')
        ..calls('patch', {
          'path': 'HEARTBEAT.md',
          'old_string': '- [ ] Look at the news',
          'new_string': '- [x] Look at the news',
        })
        ..says('ok');
      await phone.submit('Look at the page');
      final prompt = (await phone.next<PromptOpened>()).prompt;
      expect((prompt as ApprovalPrompt).toolName, 'patch');
    });

    test('is in what each run is told, too', () async {
      phone.model.says('ok');
      await run(await create());
      final told = phone.model.requests.last.messages.first.parts
          .whereType<TextPart>()
          .map((part) => part.text)
          .join();
      expect(told, contains('notes/<name>.md'));
    });
  });
}
