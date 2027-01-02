import 'dart:async';
import 'dart:convert';

import 'package:fc_client/src/api/models.dart';
import 'package:fc_client/src/api/routine_triggers.dart';
import 'package:fc_client/src/api/routines.dart';
import 'package:fc_client/src/hermes/books/routine_codec.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:fc_runtime/fc_runtime.dart' show CronHold;
import 'package:test/test.dart';

import 'support/fake_hermes.dart';
import 'support/rig.dart';

JsonMap body(HttpCall call) => tryDecodeJsonObject(utf8.decode(call.body))!;

Map<String, Object?> job({
  Map<String, Object?> schedule = const {'kind': 'interval', 'minutes': 120},
  String state = 'scheduled',
}) => {
  'id': 'j1',
  'name': 'Digest',
  'prompt': 'Summarize',
  'schedule': schedule,
  'schedule_display': 'every 120m',
  'deliver': 'local',
  'enabled': true,
  'state': state,
  'profile': 'default',
  'something_new': 'kept by the server',
};

FakeHermes withRoutines() {
  final server = FakeHermes();
  server.routes['GET /api/cron/jobs'] = (_) => HttpReply.json({
    'jobs': [job()],
  });
  return server;
}

void main() {
  test('agents are the profiles, the default one first', () async {
    final server = FakeHermes()
      ..profiles = [
        {'name': 'work', 'display_name': 'Work', 'provider': 'openai'},
        {'name': 'default', 'is_default': true, 'model': 'x/sonnet'},
      ];
    final rig = Rig(server: server);
    await rig.connect();

    final agents = rig.machine.agents.all.value;

    expect(agents.map((a) => a.name), ['Hermes', 'Work']);
    expect(agents.first.isDefault, isTrue);
    expect(agents.first.model, 'x/sonnet');
  });

  test('the model of an agent keeps its account', () async {
    final server = FakeHermes()
      ..profiles = [
        {
          'name': 'default',
          'is_default': true,
          'model': 'openai/sol',
          'provider': 'openrouter',
        },
      ];
    final rig = Rig(server: server);
    await rig.connect();
    // Without it, this would be the model of an account at OpenAI.
    expect(rig.machine.agents.all.value.single.model, 'openrouter/openai/sol');
  });

  test('unchanged agents are not published again', () async {
    final rig = Rig();
    await rig.connect();
    var changes = 0;
    final subscription = rig.machine.agents.all.changes.listen(
      (_) => changes++,
    );
    addTearDown(subscription.cancel);

    await rig.machine.agents.refresh();
    await settle();

    expect(changes, 0);
  });

  test('a change during a read is in the list that was asked for', () async {
    final server = FakeHermes();
    final rig = Rig(server: server);
    await rig.connect();
    final answers = <Completer<Object?>>[];
    server.methods['profiles.list'] = (_) {
      answers.add(Completer());
      return answers.last.future;
    };
    Map<String, Object?> named(String name) => {
      'profiles': [
        {'name': 'default', 'is_default': true, 'display_name': name},
      ],
    };

    final before = rig.machine.agents.refresh();
    await settle();
    final after = rig.machine.agents.refresh();
    final alsoAfter = rig.machine.agents.refresh();
    answers.single.complete(named('Old'));
    await before;
    await settle();
    answers.last.complete(named('New'));
    await (after, alsoAfter).wait;

    expect(rig.machine.agents.all.value.single.name, 'New');
    expect(answers, hasLength(2));
  });

  test('models that need a yes, and a provider that did not answer', () async {
    final server = FakeHermes();
    server.methods['model.options'] = (_) => {
      'providers': [
        {
          'slug': 'a',
          'name': 'A',
          'models': ['learns', 'plain'],
          'selection_warnings': {'learns': 'It learns from you. Use it?'},
        },
        {
          'slug': 'b',
          'name': 'Studio',
          'models': ['saved'],
          'unreachable': true,
        },
      ],
    };
    final rig = Rig(server: server);
    await rig.connect();
    await rig.machine.models.refresh();

    final [learns, plain, saved] = rig.machine.models.menu.value.options;
    expect(learns.question, 'It learns from you. Use it?');
    expect((plain.question, plain.warning), (null, null));
    expect((plain.isUnreachable, saved.isUnreachable), (false, true));
  });

  test('models of set up providers, with their efforts', () async {
    final server = FakeHermes();
    server.methods['model.options'] = (_) => {
      'model': 'thinks',
      'provider': 'a',
      'providers': [
        {
          'slug': 'a',
          'name': 'A',
          'models': ['thinks', 'plain', 'gone'],
          'unavailable_models': ['gone'],
          // Ours; only the phone sends it.
          'vision_models': {'thinks': true},
          'model_facts': {
            'thinks': {
              'name': 'Thinks 2',
              'context_window': 200000,
              'input_price': 2,
              'output_price': 10.5,
            },
          },
          'featured_models': ['plain'],
          'selection_warnings': {'plain': 'It trains on your data.'},
          'capabilities': {
            'thinks': {
              'reasoning': true,
              'reasoning_efforts': ['high', 'low'],
              'can_disable_reasoning': true,
            },
          },
        },
        {
          'slug': 'b',
          'name': 'B',
          'models': ['locked'],
          'authenticated': false,
        },
      ],
    };
    final rig = Rig(server: server);
    await rig.connect();

    await rig.machine.models.refresh();
    await rig.machine.models.refresh();

    final menu = rig.machine.models.menu.value;
    // Agents of the phone keep a model together with its provider.
    expect(menu.options.map((o) => o.id), ['a/thinks', 'a/plain']);
    expect(menu.options.map((o) => o.name), ['Thinks 2', 'plain']);
    final [thinks, plain] = menu.options;
    expect(thinks.price, (input: 2.0, output: 10.5));
    expect(thinks.contextWindow, 200000);
    expect((thinks.isFeatured, plain.isFeatured), (false, true));
    expect((thinks.trainsOnChats, plain.trainsOnChats), (false, true));
    // The phone has facts of every model that its provider lists.
    expect((thinks.isListed, plain.isListed), (true, false));
    expect(menu.options.first.efforts, ['none', 'low', 'high']);
    expect(menu.options.map((o) => o.seesImages), [true, null]);
    expect(menu.options.last.efforts, isEmpty);
    expect(menu.defaultId, 'a/thinks');
    expect(menu.find('plain')?.id, 'a/plain');
    expect(server.paramsOf('model.options'), hasLength(1));
  });

  test('a model of several accounts is found through the right one', () {
    ModelOption option(String provider, String id) =>
        ModelOption(id: '$provider/$id', name: id, provider: provider);
    final menu = ModelMenu(
      options: [
        option('router', 'openai/sol'),
        option('plan', 'sol'),
        option('openai', 'sol'),
      ],
      defaultId: 'openai/sol',
      defaultProvider: 'openai',
    );
    // The name alone means the account whose own model it is.
    expect(menu.find('sol')?.provider, 'plan');
    expect(menu.find('openai/sol')?.provider, 'openai');
    for (final provider in ['plan', 'openai']) {
      expect(menu.find('sol', provider: provider)?.provider, provider);
    }
    expect(menu.find('openai/sol', provider: 'router')?.provider, 'router');
    expect(menu.usual?.provider, 'openai');
    // Nothing is said to be in use through another account.
    final without = ModelMenu(
      options: menu.options.take(2).toList(),
      defaultId: menu.defaultId,
      defaultProvider: menu.defaultProvider,
    );
    expect(without.usual, isNull);
    // The menu of a server of others says "openai-api" for its "openai".
    const others = ModelMenu(
      options: [ModelOption(id: 'sol', name: 'Sol', provider: 'openai-api')],
    );
    expect(others.find('sol', provider: 'openai')?.name, 'Sol');
  });

  test('routines are read while somebody follows them', () async {
    final rig = Rig(server: withRoutines());
    await rig.connect();
    expect(rig.server.paths, isNot(contains('GET /api/cron/jobs')));
    final book = rig.machine.routines;

    final subscription = book.all.changes.listen((_) {});
    addTearDown(subscription.cancel);
    await until(() => book.all.value.isNotEmpty);

    final routine = book.all.value.single;
    expect(routine.timing, isA<RunEvery>());
    expect((routine.timing as RunEvery).interval, const Duration(hours: 2));
    expect(routine.deliverTo, isNull);
    expect(routine.canEdit, isTrue);
  });

  test('saving sends what changed and nothing else', () async {
    final server = withRoutines();
    final sent = <JsonMap>[];
    server.routes['PUT /api/cron/jobs/j1'] = (call) {
      sent.add(body(call));
      return HttpReply.json({...job(), 'name': 'Morning'});
    };
    final rig = Rig(server: server);
    await rig.connect();
    final book = rig.machine.routines;
    await book.refresh();
    final routine = book.all.value.single;

    final saved = await book.save(
      routine,
      RoutineDraft(
        agentId: routine.agentId,
        name: 'Morning',
        prompt: routine.prompt,
        timing: routine.timing,
      ),
    );

    expect(sent.single['updates'], {'name': 'Morning'});
    expect(saved.name, 'Morning');
    expect(book.all.value.single.name, 'Morning');
  });

  test('every kind of schedule goes there and back', () {
    HermesCronJob parsed(Map<String, Object?> schedule) =>
        HermesCronJob.fromJson(job(schedule: schedule));
    final once = timingOf(
      parsed({'kind': 'once', 'run_at': '2026-05-01T09:00:00+02:00'}),
    );
    expect((once as RunOnce).at, DateTime.utc(2026, 5, 1, 7));
    expect(scheduleTextOf(once), '2026-05-01T07:00:00.000Z');

    final cron = timingOf(parsed({'kind': 'cron', 'expr': '0 9 * * 1-5'}));
    expect(scheduleTextOf(cron), '0 9 * * 1-5');
    expect(scheduleTextOf(const RunEvery(Duration(hours: 2))), 'every 120m');

    HermesCronJob worded(String text) =>
        HermesCronJob.fromJson({'id': 'j', 'schedule': text});
    expect(timingOf(worded('every 3h')), isA<RunEvery>());
    expect(timingOf(worded('*/5 * * * *')), isA<RunByCron>());
    expect(timingOf(worded('when the moon is full')), isA<RunOtherwise>());
  });

  test('what a routine waits for goes there and back', () {
    for (final trigger in const [
      PageChanges(
        'https://example.com/',
        every: Duration(hours: 2),
        text: 'sale',
      ),
      FileChanges('list.txt', every: Duration(minutes: 15)),
      MailComes(every: Duration(hours: 1)),
      MailComes(
        account: 'me@example.com',
        from: 'ana',
        text: 'bill',
        every: Duration(minutes: 15),
      ),
      WebhookCalls(),
      MessageComes(channel: 'telegram', chat: '7', text: 'help'),
      MessageComes(),
      PlaceCrosses(
        name: 'Home',
        latitude: 1.5,
        longitude: 2,
        radius: 200,
        way: PlaceWay.leave,
      ),
      PlaceCrosses(
        name: 'Home',
        latitude: 1.5,
        longitude: 2,
        radius: 50,
        way: PlaceWay.both,
      ),
      PageChanges(
        'http://nas.local/',
        every: Duration(minutes: 5),
        isHome: true,
      ),
      RoutineEnds('news'),
      ChargingBegins(),
    ]) {
      final fields = newJobFields(
        RoutineDraft(
          agentId: 'default',
          name: 'Wait',
          prompt: 'Look',
          timing: RunOnEvent(trigger),
          repeatLimit: 3,
        ),
      );
      expect(fields.containsKey('schedule'), isFalse);
      expect(fields['repeat'], 3);
      final read = routineOf(
        HermesCronJob.fromJson({
          ...job(schedule: {'kind': 'event'}),
          'next_run_at': '2026-05-01T10:00:00Z',
          'trigger': fields['trigger'],
          'trigger_state': {
            'looked_at': '2026-05-01T09:00:00Z',
            'has_key': true,
          },
        }),
        machineId: 'm',
        agentId: 'default',
      );
      expect((read.timing as RunOnEvent).trigger, trigger);
      // The next look is no next run.
      expect(read.nextRunAt, isNull);
      expect(read.triggerNews!.hasKey, isTrue);
      expect(read.triggerNews!.lookedAt, DateTime.utc(2026, 5, 1, 9));
      RoutineDraft draft(RoutineTiming timing) => RoutineDraft(
        agentId: read.agentId,
        name: read.name,
        prompt: read.prompt,
        timing: timing,
        model: read.model,
        deliverTo: read.deliverTo,
        repeatLimit: read.repeatLimit,
      );
      expect(changedFields(read, draft(read.timing)), isEmpty);
      expect(changedFields(read, draft(const RunEvery(Duration(hours: 1)))), {
        'schedule': 'every 60m',
      });
    }
    final newer = HermesCronJob.fromJson({
      ...job(schedule: {'kind': 'event'}),
      'schedule_display': 'When it rains',
      'trigger': {'event': 'rain'},
    });
    expect((timingOf(newer) as RunOtherwise).text, 'When it rains');
  });

  test('why a routine that is due has not started', () {
    RoutineWait? waiting(String? reason) => routineOf(
      HermesCronJob.fromJson({...job(), 'waiting_reason': reason}),
      machineId: 'm1',
      agentId: 'default',
    ).waitingFor;

    expect(waiting(null), isNull);
    // A phone in another language says it for programs as well.
    expect(
      routineOf(
        HermesCronJob.fromJson({
          ...job(),
          'waiting_reason': 'Der Akku ist fast leer',
          'waiting_kind': CronHold.emptyBattery.token,
        }),
        machineId: 'm1',
        agentId: 'default',
      ).waitingFor,
      const RoutineWait(
        RoutineWaitKind.emptyBattery,
        text: 'Der Akku ist fast leer',
      ),
    );
    // The texts that the gateway of the phone sends.
    expect(
      waiting(CronHold.emptyBattery.text)?.kind,
      RoutineWaitKind.emptyBattery,
    );
    expect(waiting(CronHold.overheated.text)?.kind, RoutineWaitKind.overheated);
    expect(
      routineOf(
        HermesCronJob.fromJson({
          ...job(),
          'waiting_reason': CronHold.offline.text,
          'waiting_kind': CronHold.offline.token,
        }),
        machineId: 'm1',
        agentId: 'default',
      ).waitingFor?.kind,
      RoutineWaitKind.offline,
    );
    expect(
      waiting('The disk is full'),
      const RoutineWait(RoutineWaitKind.other, text: 'The disk is full'),
    );
  });

  test('only the gateway of this app keeps the beat of an interval', () {
    DateTime? countsFrom(Map<String, Object?> more) => routineOf(
      HermesCronJob.fromJson({
        ...job(),
        'created_at': '2026-05-01T09:00:00+02:00',
        ...more,
      }),
      machineId: 'm1',
      agentId: 'default',
    ).countsFrom;

    expect(countsFrom({}), isNull);
    expect(countsFrom({'unread_count': 0}), DateTime.utc(2026, 5, 1, 7));
  });

  test('a result that did not arrive is no failed run, and says why', () {
    final routine = routineOf(
      HermesCronJob.fromJson({
        ...job(),
        'last_status': 'delivery_failed',
        'last_delivery_error': 'Telegram: chat not found',
      }),
      machineId: 'm1',
      agentId: 'default',
    );

    expect(routine.lastResult, RoutineResult.notSent);
    expect(routine.lastError, 'Telegram: chat not found');
  });

  test('a run that failed has failed, although it has a chat', () {
    RoutineRun run(Map<String, Object?> more) => runOf(
      HermesSessionRow.fromJson({
        'id': 'cron_j1_20260501',
        'started_at': 10,
        'ended_at': 20,
        ...more,
      }),
      machineId: 'm1',
      agentId: 'default',
    );

    // The gateway of this app: an ordinary session row, and the outcome.
    final ours = run({
      'archived': false,
      'scheduler_owned': false,
      'execution_outcome': {'status': 'failed'},
    });
    expect(ours.result, RoutineResult.failed);
    expect(ours.chat?.chatId, 'cron_j1_20260501');

    // Hermes adds how the delivery went, and the id of the attempt.
    RoutineResult hermes(String status) => run({
      'end_reason': 'cron_complete',
      'cron_execution_id': 'e1',
      'execution_outcome': {
        'status': status,
        'delivery_outcome': {'status': 'delivered'},
      },
    }).result;
    expect(hermes('failed'), RoutineResult.failed);
    expect(hermes('completed'), RoutineResult.ok);
    expect(hermes('cancelled'), RoutineResult.stopped);
    expect(hermes('unknown'), RoutineResult.stopped);
    expect(hermes('missed'), RoutineResult.skipped);
  });

  test('a run without a session tells how it went in its title', () {
    RoutineRun run(String title) => runOf(
      HermesSessionRow.fromJson({
        'id': 'cron_output:j1:exec:0',
        'title': title,
        'preview': 'no such file',
        'ended_at': 10,
      }),
      machineId: 'm1',
      agentId: 'default',
    );

    expect(run('FAILED · no such file').result, RoutineResult.failed);
    expect(run('MISSED · missed ×3').result, RoutineResult.skipped);
    expect(run('COMPLETED · Script-only run').result, RoutineResult.ok);
    expect(run('Script-only run').result, RoutineResult.ok);
  });

  test('a past run without a chat has none', () {
    final run = runOf(
      HermesSessionRow.fromJson({'id': 'cron_output:j1:x', 'ended_at': 10}),
      machineId: 'm1',
      agentId: 'default',
    );

    expect(run.chat, isNull);
    expect(run.result, RoutineResult.ok);
  });

  test('a switch that the server refuses flips back', () async {
    final server = FakeHermes();
    server.routes['GET /api/skills'] = (_) => HttpReply.json({
      'skills': [
        {'name': 'notes', 'enabled': true},
      ],
    });
    server.routes['PUT /api/skills/toggle'] = (_) =>
        HttpReply.json({'detail': 'locked'}, status: 403);
    final rig = Rig(server: server);
    await rig.connect();
    final skills = rig.machine.skills;
    await skills.refresh('default');
    final seen = <bool>[];
    final subscription = skills
        .of('default')
        .changes
        .listen((list) => seen.add(list.single.isEnabled));
    addTearDown(subscription.cancel);

    await expectLater(
      skills.setEnabled('default', 'notes', enabled: false),
      throwsA(anything),
    );
    await settle();

    expect(seen, [false, true]);
  });
}
