import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'methods.dart';

void main() {
  late Methods catalog;

  setUp(() async => catalog = await Methods.open());

  CronService cron() => catalog.phone.runtime.cron;

  Future<CronJob> routine(String name, {DeliveryTarget? deliver}) =>
      cron().create(
        CronDraft(
          agentId: catalog.phone.runtime.agents.defaultAgent.id,
          name: name,
          prompt: 'Go',
          schedule: const RunEvery(Duration(hours: 2)),
          deliver: deliver,
        ),
        by: Principal.owner,
      );

  Future<void> run(CronJob job) async {
    await cron().trigger(job.id, requestId: job.name, by: Principal.owner);
    await catalog.phone.until(() => cron().runs(job.id).single.endedAt != null);
  }

  Future<JsonMap> list([JsonMap params = const {}]) =>
      catalog.call('inbox.list', params);

  test('shows results of routines until somebody read them', () async {
    expect(await list(), {
      'items': <Object?>[],
      'unread_count': 0,
      'archive': true,
    });
    catalog.phone.model
      ..says('Rain at noon.')
      ..says('Told them.');
    final weather = await routine('Weather');
    await run(weather);
    // Read in the chat it goes to.
    await run(
      await routine(
        'Greeting',
        deliver: const DeliveryTarget(channel: 'telegram', chatId: '7'),
      ),
    );

    final answer = await list({'limit': 200});
    final item = answer.objects('items').single;
    expect(item, containsPair('job_id', weather.id));
    expect(item, containsPair('job_name', 'Weather'));
    expect(item, containsPair('preview', 'Rain at noon.'));
    expect((item['unread'], item['running']), (true, false));
    expect(answer['unread_count'], 1);

    final id = item['session_id'];
    final read = {'session_id': id, 'unread': false};
    expect(await catalog.call('inbox.read', {'session_id': id}), read);
    expect(await catalog.call('inbox.read', {'session_id': id}), read);
    expect((await list())['unread_count'], 0);
    // The app counts the same.
    expect(cron().find(weather.id)!.unreadCount, 0);

    await catalog.call('inbox.read', {'session_id': id, 'read': false});
    expect((await list())['unread_count'], 1);
  });

  test(
    'a failure without a chat is read by its place among the runs',
    () async {
      catalog.phone.model.fails(LlmFailure.auth);
      final job = await routine('Weather');
      await run(job);
      final session = catalog.phone.runtime.sessions.find(
        cron().runs(job.id).single.sessionId!,
      )!;
      await catalog.phone.runtime.sessions.mutate(
        SessionMutation(
          sessionId: session.id,
          requestId: 'gone',
          change: const DeleteSession(),
        ),
        by: Principal.owner,
      );
      expect(cron().find(job.id)!.unreadCount, 1);

      final id = 'cron_output:${job.id}:${cron().runs(job.id).single.id}';
      expect(await catalog.call('inbox.read', {'session_id': id}), {
        'session_id': id,
        'unread': false,
      });
      expect(cron().find(job.id)!.unreadCount, 0);
      expect(
        (await catalog.refused('inbox.read', {
          'session_id': 'cron_output:${job.id}:nothing',
        })).data,
        containsPair('reason', 'not_found'),
      );
    },
  );

  test('a result that is archived leaves the list', () async {
    catalog.phone.model.says('Rain at noon.');
    await run(await routine('Weather'));
    final item = (await list()).objects('items').single;
    expect(item, isNot(contains('failed')));
    final id = item.str('session_id')!;
    final runtime = catalog.phone.runtime;
    for (final isArchived in [true, false]) {
      await runtime.sessions.mutate(
        SessionMutation(
          sessionId: id,
          requestId: 'archive $isArchived',
          change: ChangeListing(isArchived: isArchived),
        ),
        by: Principal.owner,
      );
      final answer = await list();
      expect(answer.objects('items'), hasLength(isArchived ? 0 : 1));
      expect(answer['unread_count'], isArchived ? 0 : 1);
    }
  });

  test('a failure is one until somebody writes in its chat', () async {
    catalog.phone.model.fails(LlmFailure.auth);
    await run(await routine('Weather'));
    final item = (await list()).objects('items').single;
    expect(item['failed'], isTrue);
    catalog.phone.model.says('Now it works.');
    await catalog.phone.ask('Again', sessionId: item.str('session_id'));
    expect((await list()).objects('items').single, isNot(contains('failed')));
  });

  test('refuses other chats and wrong limits', () async {
    final chat = await catalog.phone.newSession();
    expect(
      (await catalog.refused('inbox.read', {'session_id': chat.id})).data,
      containsPair('reason', 'not_found'),
    );
    for (final limit in [0, 201]) {
      expect(
        (await catalog.refused('inbox.list', {'limit': limit})).data,
        containsPair('reason', 'invalid_params'),
      );
    }
  });
}
