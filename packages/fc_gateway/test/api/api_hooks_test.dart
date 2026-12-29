import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/src/api/hook_routes.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'api_harness.dart';

/// What programs elsewhere send: something for a routine that waits for it, and
/// a task as version 1 took it.
void main() {
  late Api api;
  setUp(() async => api = await Api.start());

  CronService cron() => api.phone.runtime.cron;

  group('the webhook of a routine', () {
    late CronJob job;
    late String key;
    late String path;

    setUp(() async {
      job = await cron().create(
        const CronDraft(
          agentId: 'default',
          name: 'Orders',
          prompt: 'Say what was ordered',
          schedule: RunWhen(WebhookCame()),
        ),
        by: Principal.owner,
      );
      key = await cron().triggers.renewHookKey(job.id);
      path = '/v1/hooks/${job.id}';
    });

    DateTime? cameAt() => cron().triggers.stateOf(job.id).changedAt;

    test(
      'plans a run, and the model hears of it as text from outside',
      () async {
        final reply = await api.post(path, {'order': '3 lamps'}, key: key);
        expect(reply.status, 202);
        expect(reply.json, {'ok': true, 'accepted': true});
        expect(cameAt(), isNotNull);
        final next = cron().find(job.id)!.nextRunAt!;
        expect(
          next.difference(DateTime.now()).inSeconds,
          inInclusiveRange(1, 60),
        );
        // It gathers for a moment first.
        expect(api.phone.model.requests, isEmpty);
      },
    );

    test('counts the same event once', () async {
      const headers = {'idempotency-key': 'order-1'};
      await api.send('POST', path, body: {'a': 1}, key: key, headers: headers);
      final first = cameAt();
      final again = await api.send(
        'POST',
        path,
        body: {'a': 1},
        key: key,
        headers: headers,
      );
      expect(again.status, 202);
      expect(cameAt(), first);
    });

    test('opens with nothing but its key', () async {
      final others = await cron().triggers.renewHookKey(
        (await cron().create(
          const CronDraft(
            agentId: 'default',
            prompt: 'Other',
            schedule: RunWhen(WebhookCame()),
          ),
          by: Principal.owner,
        )).id,
      );
      for (final wrong in ['', 'wrong', others, api.ownerKey]) {
        final reply = await api.post(path, {'a': 1}, key: wrong);
        expect(reply.status, 401, reason: wrong);
      }
      expect((await api.post('/v1/hooks/none', null, key: key)).status, 401);
      // And the key opens nothing else.
      expect((await api.get('/api/jobs', key: key)).status, 401);
      final renewed = await cron().triggers.renewHookKey(job.id);
      expect((await api.post(path, null, key: key)).status, 401);
      expect((await api.post(path, null, key: renewed)).status, 202);
    });

    test('says that it is paused, or that this is too much', () async {
      await cron().save(job.copyWith(state: CronJobState.paused));
      final paused = await api.post(path, {'a': 1}, key: key);
      expect((paused.status, paused.code), (409, 'routine_paused'));
      final long = await api.post(
        path,
        'x' * (HookRoutes.maxBody + 1),
        key: key,
      );
      expect(long.status, 413);
      expect(cameAt(), isNull);
    });
  });

  group('/v1/tasks', () {
    test('starts a task and does not wait for it', () async {
      api.phone.model.says('Done.');
      final reply = await api.post('/v1/tasks', {'message': 'Sum up'});
      expect(reply.status, 202);
      expect(reply.json, {
        'ok': true,
        'accepted': true,
        'session_key': 'webhook:default',
        'run_id': isA<String>(),
      });
      final run = '/v1/runs/${reply.json.str('run_id')}';
      await api.phone.until(() => api.phone.runtime.sessions.active.isEmpty);
      final status = (await api.get(run)).json;
      expect((status['status'], status['output']), ('completed', 'Done.'));
    });

    test('goes on in the conversation it names', () async {
      api.phone.model
        ..says('One.')
        ..says('Two.');
      for (final text in ['first', 'second']) {
        await api.post('/v1/tasks', {'text': text, 'session_key': 'orders'});
        await api.phone.until(() => api.phone.runtime.sessions.active.isEmpty);
      }
      final sessions = (await api.get('/api/sessions')).json;
      expect(sessions.objects('data'), hasLength(1));
      expect(api.phone.model.requests.last.messages, hasLength(greaterThan(2)));
    });

    test('needs a key and something to do', () async {
      expect((await api.post('/v1/tasks', {'text': 'x'}, key: '')).status, 401);
      expect((await api.post('/v1/tasks', {'text': ' '})).status, 400);
      expect((await api.post('/v1/tasks', {'message': 5})).status, 400);
    });
  });
}
