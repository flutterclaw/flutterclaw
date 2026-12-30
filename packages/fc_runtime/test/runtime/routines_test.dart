import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

/// Routines of a whole runtime: what their owner can stop, read and allow.
void main() {
  late TestRuntime phone;
  late FakeTool send;

  setUp(() async {
    phone = await TestRuntime.open(tearDown: addTearDown);
    send = FakeTool(
      'post_note',
      risk: ToolRisk.outbound,
      toolset: 'notes',
      scope: 'one board',
    );
    phone.runtime.tools.register(send);
  });

  CronService cron() => phone.runtime.cron;

  Future<CronJob> create({
    List<String>? toolsets,
    DeliveryTarget? deliver,
    String name = 'Report',
    Principal by = Principal.owner,
  }) => cron().create(
    CronDraft(
      agentId: 'default',
      name: name,
      prompt: 'Say what is new',
      schedule: const RunEvery(Duration(days: 1)),
      toolsets: toolsets,
      deliver: deliver,
    ),
    by: by,
  );

  var requests = 0;
  Future<CronRun> start(CronJob job) =>
      cron().trigger(job.id, requestId: 'r${requests++}', by: Principal.owner);

  Future<CronRun> run(CronJob job) async {
    final run = await start(job);
    CronRun now() =>
        cron().runs(job.id).firstWhere((other) => other.id == run.id);
    await phone.until(() => now().status != 'running');
    return now();
  }

  CronJob reload(CronJob job) => cron().find(job.id)!;

  Matcher refusedWith(RefusalReason reason) => throwsA(
    isA<RuntimeRefusal>().having((refusal) => refusal.reason, 'reason', reason),
  );

  group('stopping a run', () {
    test('ends its turn and is over when it returns', () async {
      final job = await create();
      phone.model.hangs();
      final going = await start(job);
      await phone.until(() => phone.model.requests.isNotEmpty);
      await expectLater(start(job), refusedWith(RefusalReason.sessionBusy));

      expect(await cron().cancel(job.id), isTrue);
      final stopped = cron().runs(job.id).single;
      expect(stopped.id, going.id);
      expect(stopped.status, 'interrupted');
      expect(phone.runtime.sessions.active, isEmpty);
      expect(await cron().cancel(job.id), isFalse);

      phone.model.says('News');
      expect((await run(job)).status, 'ok');
    });

    test('works from its first moment on', () async {
      final job = await create();
      phone.model.hangs();
      await start(job);
      expect(await cron().cancel(job.id), isTrue);
      expect(cron().runs(job.id).single.status, 'interrupted');
      expect(phone.runtime.sessions.active, isEmpty);
    });

    test('works while its prompt is being stored', () async {
      final job = await create();
      phone.model.hangs();
      final stopping = phone.runtime.events
          .firstWhere((event) => event is SessionCreated)
          .then((_) => cron().cancel(job.id));
      await start(job);
      expect(await stopping, isTrue);
      expect(cron().runs(job.id).single.status, 'interrupted');
      expect(phone.runtime.sessions.active, isEmpty);
    });
  });

  group('who changed it', () {
    test('is recorded for the app, a client and the agent', () async {
      const client = Principal(
        id: 'client-1',
        surface: Surface.client,
        label: 'Hermes on Studio',
        canApprove: true,
      );
      final job = await create(by: client);
      expect(job.lastChange!.by, 'client-1');
      expect(job.lastChange!.label, 'Hermes on Studio');

      final renamed = await cron().save(job.copyWith(name: 'News'));
      expect(renamed.lastChange!.by, Principal.owner.id);
      expect(renamed.lastChange!.isByAgent, isFalse);

      phone.model
        ..calls('cronjob_manage', {'action': 'pause', 'job_id': job.id})
        ..says('Paused.');
      await phone.ask('Pause the news');
      expect(reload(job).state, CronJobState.paused);
      expect(reload(job).lastChange!.isByAgent, isTrue);
      expect(reload(job).lastChange!.label, 'FlutterClaw');
    });

    test('is not touched by a run', () async {
      final job = await create();
      phone.model.says('News');
      await run(job);
      expect(reload(job).lastChange!.at, job.lastChange!.at);
      expect(reload(job).lastChange!.by, Principal.owner.id);
    });
  });

  group('results nobody has read', () {
    test('count until the conversation of the run is read', () async {
      final job = await create();
      phone.model
        ..says('One')
        ..says('Two');
      final first = await run(job);
      expect(first.isUnread, isTrue);
      await run(job);
      expect(reload(job).unreadCount, 2);

      await phone.runtime.sessions.mutate(
        SessionMutation(
          sessionId: first.sessionId!,
          requestId: 'read',
          change: const ChangeListing(isUnread: false),
        ),
        by: Principal.owner,
      );
      expect(reload(job).unreadCount, 1);
      expect([
        for (final run in cron().runs(job.id)) run.isUnread,
      ], unorderedEquals([true, false]));
    });

    test('are read all at once, with their conversations and the '
        'notification', () async {
      final job = await create();
      phone.model.says('One');
      final result = await run(job);
      expect(phone.host.notifier.visible, isNotEmpty);
      await cron().markRead(job.id);
      expect(reload(job).unreadCount, 0);
      expect(phone.runtime.sessions.find(result.sessionId!)!.isUnread, isFalse);
      expect(phone.host.notifier.visible, isEmpty);
    });

    test('are neither silent ones nor those that went to a chat', () async {
      phone.runtime.attachChannels(FakeChannels());
      final silent = await create();
      phone.model.says('[SILENT]');
      expect((await run(silent)).isUnread, isFalse);
      final sent = await create(
        name: 'Sent',
        deliver: const DeliveryTarget(channel: 'telegram', chatId: '7'),
      );
      phone.model.says('News');
      expect((await run(sent)).isUnread, isFalse);
    });

    test('are failures only until a run succeeds', () async {
      final job = await create();
      phone.model
        ..fails(LlmFailure.auth)
        ..says('[SILENT]');
      expect((await run(job)).isUnread, isTrue);
      expect(reload(job).unreadCount, 1);
      await run(job);
      expect(reload(job).unreadCount, 0);
    });
  });

  group('a tool that asks', () {
    Future<List<String>> offeredIn(CronJob job) async {
      phone.model.requests.clear();
      phone.model.says('Fine.');
      await run(job);
      return [for (final tool in phone.model.requests.first.tools) tool.name];
    }

    test('is there for the one routine its owner allowed it for', () async {
      final job = await create();
      final other = await create(name: 'Other');
      expect(await offeredIn(job), isNot(contains('post_note')));

      final rule = await phone.runtime.tools.allowInRoutine(
        job.id,
        'post_note',
      );
      expect(rule.routineId, job.id);
      expect(rule.label, contains('Report'));
      expect(phone.runtime.tools.rules(agentId: 'default'), [
        isA<ApprovalRule>().having((rule) => rule.id, 'id', rule.id),
      ]);
      expect(await offeredIn(other), isNot(contains('post_note')));
      expect(await offeredIn(job), contains('post_note'));

      phone.model
        ..calls('post_note', {})
        ..says('Posted.');
      await run(job);
      expect(send.calls, hasLength(1));

      // In a chat it still asks.
      phone.model.calls('post_note', {});
      await phone.submit('Post it');
      await phone.next<PromptOpened>();
      expect(send.calls, hasLength(1));
      await phone.runtime.prompts.interrupt(phone.sessionId);

      await phone.runtime.tools.removeRule(rule.id);
      expect(await offeredIn(job), isNot(contains('post_note')));
    });

    test('is there when it only reads, so that the user learns that it is '
        'wanted', () async {
      final read = FakeTool('whereabouts', risk: ToolRisk.readPrivate);
      phone.runtime.tools.register(read);
      final job = await create();
      expect(await offeredIn(job), contains('whereabouts'));

      phone.model
        ..calls('whereabouts', {})
        ..says('I may not know where you are.');
      await run(job);
      expect(read.calls, isEmpty);
      final answer = phone.model.requests.last.messages.last.parts
          .whereType<ToolResultPart>()
          .single;
      expect(
        (answer.parts.single as TextPart).text,
        contains('allow it for this routine'),
      );

      await phone.runtime.tools.allowInRoutine(job.id, 'whereabouts');
      phone.model
        ..calls('whereabouts', {})
        ..says('You are at home.');
      await run(job);
      expect(read.calls, hasLength(1));
    });

    test('says that the routine has changed, also when it is taken '
        'back', () async {
      final job = await create();
      final rule = await phone.runtime.tools.allowInRoutine(
        job.id,
        'post_note',
      );
      Iterable<CatalogChanged> news() => phone.events
          .whereType<CatalogChanged>()
          .where((event) => event.catalog == Catalog.cron);
      final before = news().length;
      await phone.runtime.tools.removeRule(rule.id);
      expect(news().length, before + 1);
    });

    test('is allowed once and forgotten with the routine', () async {
      final job = await create();
      final tools = phone.runtime.tools;
      final rule = await tools.allowInRoutine(job.id, 'post_note');
      expect((await tools.allowInRoutine(job.id, 'post_note')).id, rule.id);
      await cron().delete(job.id);
      expect(tools.rules(), isEmpty);
    });

    test('can be allowed next to the toolsets of the routine', () async {
      final job = await create(toolsets: const ['files']);
      expect(await offeredIn(job), isNot(contains('post_note')));
      await phone.runtime.tools.allowInRoutine(job.id, 'post_note');
      expect(await offeredIn(job), contains('post_note'));
      phone.model
        ..calls('post_note', {})
        ..says('Posted.');
      await run(job);
      expect(send.calls, hasLength(1));
    });

    test('is allowed by the owner only, and only where routines may use '
        'it', () async {
      final job = await create();
      final tools = phone.runtime.tools;
      await expectLater(
        tools.allowInRoutine(
          job.id,
          'post_note',
          by: const Principal(id: 'x', surface: Surface.client),
        ),
        refusedWith(RefusalReason.permissionDenied),
      );
      tools.register(FakeTool('buy_it', risk: ToolRisk.spend));
      await expectLater(
        tools.allowInRoutine(job.id, 'buy_it'),
        refusedWith(RefusalReason.permissionDenied),
      );
      await expectLater(
        tools.allowInRoutine(job.id, 'no_such_tool'),
        refusedWith(RefusalReason.notFound),
      );
    });

    test('cannot be allowed while a rule for all agents wants to be asked, and '
        'a permission says that it does not count', () async {
      final tools = phone.runtime.tools;
      RuleEffect? ruleOf(String name) => tools
          .toolsOf('default')
          .singleWhere((tool) => tool.descriptor.name == name)
          .rule;
      Future<void> set(Object? rules) => phone.runtime.config.patch({
        'approvals': {'tools': rules},
      });

      final job = await create();
      await tools.allowInRoutine(job.id, 'post_note');
      expect(tools.rules().single.ruleForAll, isNull);
      expect(ruleOf('post_note'), isNull);

      await set({'post_note': 'ask'});
      expect(tools.rules().single.ruleForAll, RuleEffect.ask);
      expect(ruleOf('post_note'), RuleEffect.ask);
      expect(await offeredIn(job), isNot(contains('post_note')));
      final other = await create(name: 'Other');
      await expectLater(
        tools.allowInRoutine(other.id, 'post_note'),
        refusedWith(RefusalReason.permissionDenied),
      );

      await set({'post_note': 'deny'});
      expect(tools.rules().single.ruleForAll, RuleEffect.deny);
      await set(null);
      expect(tools.rules().single.ruleForAll, isNull);
      expect(await offeredIn(job), contains('post_note'));
    });

    test(
      'that is turned off for the agent makes its permission say so',
      () async {
        final runtime = phone.runtime;
        final job = await create();
        final rule = await runtime.tools.allowInRoutine(job.id, 'post_note');
        expect((rule.gap, rule.counts), (null, true));
        final agent = runtime.agents.find('default')!;
        final toolset = send.descriptor.toolset;
        await runtime.agents.save(agent.copyWith(disabledToolsets: {toolset}));
        expect(runtime.tools.rules().single.gap, PermissionGap.toolsOff);
        expect(runtime.tools.rules().single.counts, isFalse);
        expect(await offeredIn(job), isNot(contains('post_note')));
      },
    );

    test('that no routine may use says so on its permission', () async {
      final tools = phone.runtime.tools
        ..register(FakeTool('wipe', risk: ToolRisk.control, scope: 'all'));
      for (final (name, isAllowed) in [('wipe', false), ('post_note', true)]) {
        phone.model
          ..calls(name, {})
          ..says('Done.');
        final admission = await phone.submit('Do it');
        final opened = await phone.next<PromptOpened>(
          (event) => (event.prompt as ApprovalPrompt).toolName == name,
        );
        await phone.runtime.interactions.approve(
          opened.prompt.id,
          ApprovalChoice.always,
          by: Principal.owner,
        );
        await phone.endOf(admission);
        final rule = tools.rules().singleWhere((rule) => rule.toolName == name);
        expect(rule.reachesRoutines, isAllowed, reason: name);
      }
    });

    test('keeps the permission for the task it was given for', () async {
      final job = await create();
      await phone.runtime.tools.allowInRoutine(job.id, 'post_note');
      await phone.runtime.tools.allowSiteInRoutine(job.id, 'news.example');
      phone.model.calls('cronjob_manage', {
        'action': 'update',
        'job_id': job.id,
        'prompt': 'Post something else',
      });
      await phone.submit('Change the report');
      final prompt = (await phone.next<PromptOpened>()).prompt;
      expect(
        (prompt as ApprovalPrompt).action,
        contains('May use without asking: post_note, news.example'),
      );
      expect(reload(job).prompt, 'Say what is new');
    });
  });
}
