import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'api_harness.dart';

void main() {
  late Api api;
  late String admin;
  setUp(() async {
    api = await Api.start();
    admin = api.clients.createKey(label: 'script', canAdminister: true).token;
  });

  const news = {
    'name': 'News',
    'schedule': 'every 2h',
    'prompt': 'What is new?',
  };

  Future<JsonMap> create([JsonMap more = const {}]) async {
    final reply = await api.post('/api/jobs', {...news, ...more}, key: admin);
    expect(reply.status, 200, reason: reply.text);
    return reply.json.object('job')!;
  }

  Future<(int, Object?)> refused(
    String method,
    String path, {
    Object? body,
    String? key,
  }) async {
    final reply = await api.send(method, path, body: body, key: key ?? admin);
    return (reply.status, reply.json['error']);
  }

  Future<List<String?>> names([String query = '']) async => [
    for (final job in (await api.get('/api/jobs$query')).json.objects('jobs'))
      job.str('name'),
  ];

  test('a job is created, read, changed, paused, run and deleted', () async {
    final made = await create({'unknown': true});
    final path = '/api/jobs/${made.str('id')}';
    expect(made.str('name'), 'News');
    expect(made.str('prompt'), 'What is new?');
    expect(made.flag('enabled'), isTrue);
    expect((await api.get(path)).json.object('job'), made);

    final changed = await api.send(
      'PATCH',
      path,
      body: {'name': 'Headlines', 'id': 'x'},
      key: admin,
    );
    expect(changed.json.object('job')!.str('name'), 'Headlines');
    expect(changed.json.object('job')!.str('prompt'), 'What is new?');

    final paused = await api.post('$path/pause', null, key: admin);
    expect(paused.json.object('job')!.flag('enabled'), isFalse);
    expect(await names(), isEmpty);
    expect(await names('?include_disabled=true'), ['Headlines']);
    final resumed = await api.post('$path/resume', null, key: admin);
    expect(resumed.json.object('job')!.flag('enabled'), isTrue);

    final runtime = api.phone.runtime;
    final ran = await api.post('$path/run', {'prompt': 'Briefly.'}, key: admin);
    expect(ran.json.object('job')!.str('id'), made.str('id'));
    await api.phone.until(
      () =>
          runtime.cron.runs(made.str('id')!).any((run) => run.endedAt != null),
    );

    expect((await api.send('DELETE', path, key: admin)).json, {'ok': true});
    expect(await refused('GET', path), (404, 'Job not found'));
  });

  test('says what is wrong in the words of Hermes', () async {
    for (final (more, error) in [
      ({'name': ' '}, 'Name is required'),
      ({'name': 'n' * 201}, 'Name must be ≤ 200 characters'),
      ({'schedule': ''}, 'Schedule is required'),
      ({'prompt': 'p' * 5001}, 'Prompt must be ≤ 5000 characters'),
      ({'repeat': 0}, 'Repeat must be a positive integer'),
    ]) {
      final body = {...news, ...more};
      expect(await refused('POST', '/api/jobs', body: body), (400, error));
    }
    final nonsense = {...news, 'schedule': 'now and then'};
    expect((await refused('POST', '/api/jobs', body: nonsense)).$1, 400);
    expect(await refused('GET', '/api/jobs/x'), (400, 'Invalid job ID format'));
    final path = '/api/jobs/${(await create()).str('id')}';
    expect(await refused('PATCH', path, body: {'id': 'x'}), (
      400,
      'No valid fields to update',
    ));
    expect(await refused('PATCH', path, body: {'name': 1}), (
      400,
      'Name must be a string',
    ));
  });

  test('only a key that may administer changes or starts one', () async {
    final path = '/api/jobs/${(await create()).str('id')}';
    const no = (409, 'permission_denied');
    for (final key in [api.ownerKey, api.peerKey]) {
      expect(await refused('POST', '/api/jobs', body: news, key: key), no);
      expect(await refused('POST', '$path/run', key: key), no);
      expect(await refused('DELETE', path, key: key), no);
    }
    expect(await names(), ['News']);
    // What the user has planned is no business of another agent.
    expect(await refused('GET', '/api/jobs', key: api.peerKey), no);
    expect(await refused('GET', path, key: api.peerKey), no);
    expect(api.phone.runtime.cron.jobs().single.state, CronJobState.active);
  });
}
