import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'rest_routes.dart';

void main() {
  late Rest rest;

  setUp(() async => rest = await Rest.open());

  Future<Object?> json(String path, {Map<String, String> query = const {}}) =>
      rest.send('GET', path, query: query).then((reply) {
        expect(reply.status, 200, reason: Rest.text(reply));
        return reply.json;
      });

  group('routines', () {
    Future<JsonMap> make([JsonMap more = const {}]) => rest.ok(
      'POST',
      '/api/cron/jobs',
      body: {
        'name': 'News',
        'prompt': 'Read the news',
        'schedule': '2h',
        ...more,
      },
    );

    test('are created, changed, paused and removed', () async {
      final job = await make();
      expect(job['schedule'], {
        'kind': 'interval',
        'minutes': 120,
        'display': 'every 120m',
      });
      expect(job['state'], 'scheduled');
      expect(job['profile'], 'default');
      final id = job['id']! as String;

      expect((await json('/api/cron/jobs'))! as List, hasLength(1));
      final paused = await rest.ok('POST', '/api/cron/jobs/$id/pause');
      expect(paused['enabled'], isFalse);
      final resumed = await rest.ok('POST', '/api/cron/jobs/$id/resume');
      expect(resumed['state'], 'scheduled');
      final renamed = await rest.ok(
        'PUT',
        '/api/cron/jobs/$id',
        body: {
          'updates': {'name': 'Morning', 'schedule': 'every 120m'},
        },
      );
      expect(renamed['name'], 'Morning');
      expect(renamed['next_run_at'], resumed['next_run_at']);
      expect(await rest.ok('DELETE', '/api/cron/jobs/$id'), {'ok': true});
      expect((await rest.send('GET', '/api/cron/jobs/$id')).status, 404);
    });

    test('keep their time zone until somebody changes it', () async {
      final job = await make({
        'schedule': '35 9 * * 1-5',
        'timezone': 'America/New_York',
      });
      expect(job['timezone'], 'America/New_York');
      Future<(Object?, Object?)> change(JsonMap updates) async {
        final changed = await rest.ok(
          'PUT',
          '/api/cron/jobs/${job['id']}',
          body: {'updates': updates},
        );
        return (changed['schedule_display'], changed['timezone']);
      }

      // Hermes Desktop does not know the field.
      expect(await change({'schedule': '5 10 * * 1-5'}), (
        '5 10 * * 1-5',
        'America/New_York',
      ));
      expect(await change({'timezone': 'Asia/Tokyo'}), (
        '5 10 * * 1-5',
        'Asia/Tokyo',
      ));
      expect(
        await change({'schedule': '5 10 * * 1-5', 'timezone': 'Asia/Seoul'}),
        ('5 10 * * 1-5', 'Asia/Seoul'),
      );
      expect(await change({'schedule': '0 8 * * *', 'timezone': null}), (
        '0 8 * * *',
        null,
      ));
      await change({'timezone': 'Asia/Tokyo'});
      expect(await change({'timezone': ''}), ('0 8 * * *', null));
      final refused = await rest.send(
        'PUT',
        '/api/cron/jobs/${job['id']}',
        body: {
          'updates': {'timezone': 'Nowhere/Town'},
        },
      );
      expect(refused.status, 400);
      expect(await change({'name': 'Tea'}), ('0 8 * * *', null));
    });

    test('are created paused when asked', () async {
      expect((await make({'paused': true}))['state'], 'paused');
    });

    test('run now, once per request, and list the run', () async {
      final job = await make();
      final id = job['id']! as String;
      rest.phone.model.says('done');
      await rest.ok('POST', '/api/cron/jobs/$id/trigger');
      final runs = await rest.get('/api/cron/jobs/$id/runs');
      expect(runs['runs'], hasLength(1));
    });

    test('may run only when somebody starts them', () async {
      final job = await make({'schedule': 'manual'});
      expect(job['schedule'], {'kind': 'manual', 'display': 'manual'});
      expect(job['next_run_at'], isNull);
      expect((job['enabled'], job['state']), (true, 'scheduled'));

      // How clients keep such a job on servers that need a time.
      final kept = await make({'schedule': '59 23 29 2 *', 'paused': true});
      expect(kept['schedule'], job['schedule']);
      expect(kept['state'], 'scheduled');
    });

    test('tell which run goes on, and how the last one ended', () async {
      final id = (await make())['id']! as String;
      Future<JsonMap> read() async =>
          (await json('/api/cron/jobs/$id'))! as JsonMap;
      expect((await read())['latest_execution'], isNull);

      rest.phone.model.hangs();
      await rest.ok('POST', '/api/cron/jobs/$id/trigger');
      final live = (await read()).object('live_execution')!;
      expect(live['status'], 'running');
      expect(live['job_id'], id);

      expect(await rest.ok('POST', '/api/cron/jobs/$id/cancel'), {
        'cancelled': true,
        'job_id': id,
      });
      await rest.phone.until(
        () => rest.phone.runtime.cron.runs(id).single.endedAt != null,
      );
      final after = await read();
      expect(after['live_execution'], isNull);
      expect(after.object('latest_execution')!['status'], 'cancelled');
      expect(after['last_status'], 'cancelled');
      final runs = await rest.get('/api/cron/jobs/$id/runs');
      final row = runs.objects('runs').single;
      expect(row['execution_outcome'], {'status': 'cancelled'});
      expect(row['ended_at'], greaterThanOrEqualTo(row.number('started_at')!));
    });

    test('refuse what the phone cannot run', () async {
      for (final body in [
        {'prompt': 'x', 'schedule': '2h', 'script': 'a.sh'},
        {'prompt': 'x', 'schedule': '2h', 'no_agent': true},
        {'prompt': 'x', 'schedule': 'sometimes'},
        {'prompt': '', 'schedule': '2h'},
        {'prompt': 'x'},
        {'prompt': 'x', 'schedule': '2h', 'deliver': 'telegram:1'},
        {'prompt': 'x', 'schedule': '2h', 'model': 'm', 'provider': 'nobody'},
        {'prompt': 'x', 'schedule': 2},
        {'prompt': 'x', 'schedule': '2h', 'colour': 'red'},
      ]) {
        final reply = await rest.send('POST', '/api/cron/jobs', body: body);
        expect(reply.status, 400, reason: '$body: ${Rest.text(reply)}');
      }
      expect(rest.phone.runtime.cron.jobs(), isEmpty);
    });

    test('an unknown job is not found by any action', () async {
      for (final (method, path) in [
        ('GET', '/api/cron/jobs/nope'),
        ('GET', '/api/cron/jobs/nope/runs'),
        ('PUT', '/api/cron/jobs/nope'),
        ('POST', '/api/cron/jobs/nope/pause'),
        ('POST', '/api/cron/jobs/nope/trigger'),
        ('POST', '/api/cron/jobs/nope/cancel'),
        ('DELETE', '/api/cron/jobs/nope'),
      ]) {
        final reply = await rest.send(
          method,
          path,
          body: {'updates': <String, Object?>{}},
        );
        expect(reply.status, 404, reason: '$method $path');
      }
    });
  });

  group('skills and toolsets', () {
    test('list without a folder of the phone', () async {
      final skills = (await json('/api/skills'))! as List<Object?>;
      expect(skills, isNotEmpty);
      expect((skills.first! as JsonMap)['path'], isNull);
      final text = jsonEncode(skills);
      expect(text, isNot(contains(rest.phone.home)));
    });

    test('are written, read and switched off', () async {
      const text = '---\nname: tea\ndescription: Make tea\n---\nBoil water.\n';
      await rest.ok(
        'POST',
        '/api/skills',
        body: {'name': 'tea', 'content': text},
      );
      final read = await rest.get(
        '/api/skills/content',
        query: {'name': 'tea'},
      );
      expect(read['content'], contains('Boil water'));
      await rest.ok(
        'PUT',
        '/api/skills/toggle',
        body: {'name': 'tea', 'enabled': false},
      );
      final skills = (await json('/api/skills'))! as List<Object?>;
      expect(
        skills.cast<JsonMap>().firstWhere((s) => s['name'] == 'tea')['enabled'],
        isFalse,
      );
    });

    test('a skill name never leaves the skills folder', () async {
      for (final name in ['../x', '/etc/passwd', 'a/../../b', '']) {
        final read = await rest.send(
          'GET',
          '/api/skills/content',
          query: {'name': name},
        );
        expect(read.status, anyOf(400, 404), reason: name);
        final write = await rest.send(
          'POST',
          '/api/skills',
          body: {'name': name, 'content': 'x'},
        );
        expect(write.status, 400, reason: '$name: ${Rest.text(write)}');
      }
    });

    test('toolsets are turned off for one agent', () async {
      final sets = (await json('/api/tools/toolsets'))! as List<Object?>;
      expect(sets.cast<JsonMap>().map((set) => set['name']), contains('files'));
      await rest.ok(
        'PUT',
        '/api/tools/toolsets/files',
        body: {'enabled': false},
      );
      expect(rest.phone.runtime.agents.defaultAgent.disabledToolsets, {
        'files',
      });
      final unknown = await rest.send(
        'PUT',
        '/api/tools/toolsets/nope',
        body: {'enabled': false},
      );
      expect(unknown.status, 400);
    });
  });

  group('tool servers', () {
    test('that run a program are shown, and changed on the phone', () async {
      final mcp = rest.phone.runtime.mcp;
      await mcp.saveProgram(
        const McpServer.program(
          name: 'files',
          program: McpProgram(
            command: 'npx',
            arguments: ['-y', 'some-server'],
            variables: {'API_KEY'},
          ),
        ),
        values: {'API_KEY': 'value-of-the-key'},
      );
      final list = await rest.ok('GET', '/api/mcp/servers');
      final row = asJsonMap((list['servers']! as List<Object?>).single)!;
      expect(row['transport'], 'stdio');
      expect(row['url'], isNull);
      expect(row['command'], 'npx');
      expect(row['args'], ['-y', 'some-server']);
      expect(row['env'], {'API_KEY': r'${API_KEY}'});
      expect('$list', isNot(contains('value-of-the-key')));

      Future<int> replace(JsonMap entry) async => (await rest.send(
        'PUT',
        '/api/mcp/servers',
        body: {
          'servers': {'files': entry},
        },
      )).status;
      final same = {
        for (final key in ['command', 'args', 'env']) key: row[key],
      };
      for (final change in <JsonMap>[
        {'command': 'sh'},
        {
          'args': ['-y', 'other'],
        },
        {
          'env': {'API_KEY': r'${API_KEY}', 'NODE_OPTIONS': '--require=/x'},
        },
        {
          'env': {'API_KEY': 'mine'},
        },
      ]) {
        expect(await replace({...same, ...change}), 400, reason: '$change');
      }
      expect(await replace({...same, 'enabled': false}), 200);
      expect(mcp.servers.single.isEnabled, isFalse);
      expect(mcp.servers.single.hasCredential, isTrue);
      await rest.ok(
        'PUT',
        '/api/mcp/servers/files/enabled',
        body: {'enabled': true},
      );
      expect(mcp.servers.single.isEnabled, isTrue);
      await rest.ok('DELETE', '/api/mcp/servers/files');
      expect(mcp.servers, isEmpty);
    });

    test('with an address are added, and keep their token secret', () async {
      final stdio = await rest.send(
        'POST',
        '/api/mcp/servers',
        body: {'name': 'local', 'command': 'npx'},
      );
      expect(stdio.status, 400);
      final added = await rest.ok(
        'POST',
        '/api/mcp/servers',
        body: {
          'name': 'docs',
          'url': 'https://example.com/mcp',
          'headers': {'Authorization': 'Bearer tok-123456', 'X-Team': 'blue'},
        },
      );
      expect(added['auth'], 'header');
      expect(jsonEncode(added), isNot(contains('tok-123456')));
      expect(rest.phone.runtime.mcp.servers.single.headers, {'x-team'});
      final again = await rest.send(
        'POST',
        '/api/mcp/servers',
        body: {'name': 'docs', 'url': 'https://example.com/mcp'},
      );
      expect(again.status, 409);
      await rest.ok(
        'PUT',
        '/api/mcp/servers/docs/enabled',
        body: {'enabled': false},
      );
      expect(rest.phone.runtime.mcp.servers.single.isEnabled, isFalse);
      expect(rest.phone.runtime.mcp.servers.single.hasCredential, isTrue);
      await rest.ok(
        'PUT',
        '/api/mcp/servers',
        body: {'servers': <String, Object?>{}},
      );
      expect(rest.phone.runtime.mcp.servers, isEmpty);
      expect((await rest.send('DELETE', '/api/mcp/servers/docs')).status, 404);
    });

    test('with a key in the address show stars and take them back', () async {
      const key = 'hosted-key-0001';
      const whole =
          'https://server.example.com/@owner/server/mcp?api_key=$key&profile=home';
      const shown =
          'https://server.example.com/@owner/server/mcp?api_key=***&profile=home';
      final secrets = rest.phone.host.secrets.values;
      final added = await rest.ok(
        'POST',
        '/api/mcp/servers',
        body: {'name': 'web', 'url': whole},
      );
      expect(added['url'], shown);
      await rest.ok(
        'PUT',
        '/api/mcp/servers/web/enabled',
        body: {'enabled': false},
      );

      // The editor sends back all of the list with a change of its own.
      Future<List<JsonMap>> list() async =>
          (await rest.ok('GET', '/api/mcp/servers')).objects('servers');
      JsonMap entry(JsonMap row) => {
        'url': row['url'],
        'enabled': row['enabled'],
      };
      final rows = await list();
      expect(rows.single['url'], shown);
      await rest.ok(
        'PUT',
        '/api/mcp/servers',
        body: {
          'servers': {
            'web': entry(rows.single),
            'docs': {'url': 'https://docs.example.com/mcp', 'enabled': false},
          },
        },
      );
      expect(secrets['mcp_address_web'], whole);

      // One that moves the stars learns nothing.
      for (final place in ['?q=***&profile=home', '/***', '?auth_token=***']) {
        final url = 'https://server.example.com/@owner/server/mcp$place';
        await rest.ok(
          'PUT',
          '/api/mcp/servers',
          body: {
            'servers': {
              'web': {'url': url, 'enabled': false},
            },
          },
        );
        final now = await list();
        expect(now.single['url'], url);
        expect(jsonEncode(now), isNot(contains(key)));
        expect(
          jsonEncode(rest.phone.runtime.config.snapshot.values),
          isNot(contains(key)),
        );
        expect(secrets['mcp_address_web'], contains(key));
      }
      final refused = await rest.send(
        'PUT',
        '/api/mcp/servers',
        body: {
          'servers': {
            'web': {'url': 'https://server.example.com/mcp?api_key=[redacted]'},
          },
        },
      );
      expect(refused.status, 400);
      expect(secrets['mcp_address_web'], contains(key));
    });
  });

  group('memory and usage', () {
    test('memory is counted and reset', () async {
      final runtime = rest.phone.runtime;
      await runtime.memory.replaceAll('default', AgentDocument.memory, [
        'a note',
      ]);
      final state = await rest.get('/api/memory');
      expect((state['builtin_files']! as JsonMap)['memory'], greaterThan(0));
      final reset = await rest.ok('POST', '/api/memory/reset', body: {});
      expect(reset['deleted'], ['MEMORY.md']);
      expect(runtime.memory.entries('default', AgentDocument.memory), isEmpty);
    });

    test('usage adds up the turns', () async {
      rest.phone.model.says('hello');
      await rest.phone.ask('hi');
      final usage = await rest.get(
        '/api/analytics/usage',
        query: {'days': '7'},
      );
      final totals = usage['totals']! as JsonMap;
      expect(totals['total_api_calls'], greaterThan(0));
      expect(totals['total_sessions'], 1);
      expect(usage['period_days'], 7);
      final bad = await rest.send(
        'GET',
        '/api/analytics/usage',
        query: {'days': 'week'},
      );
      expect(bad.status, 422);
    });
  });

  test('changes need an administrator', () async {
    rest.caller = Rest.guest;
    for (final (method, path) in [
      ('POST', '/api/skills'),
      ('PUT', '/api/skills/content'),
      ('PUT', '/api/skills/toggle'),
      ('PUT', '/api/tools/toolsets/files'),
      ('POST', '/api/mcp/servers'),
      ('PUT', '/api/mcp/servers'),
      ('DELETE', '/api/mcp/servers/x'),
      ('POST', '/api/mcp/servers/x/test'),
      ('PUT', '/api/mcp/servers/x/enabled'),
      ('PUT', '/api/memory/provider'),
      ('POST', '/api/memory/reset'),
      ('POST', '/api/profiles'),
      ('POST', '/api/profiles/active'),
      ('PATCH', '/api/profiles/default'),
      ('DELETE', '/api/profiles/default'),
      ('PUT', '/api/profiles/default/soul'),
      ('PUT', '/api/profiles/default/description'),
      ('PUT', '/api/profiles/default/model'),
      ('POST', '/api/model/set'),
      ('PUT', '/api/config'),
    ]) {
      final reply = await rest.send(method, path, body: {});
      expect(reply.status, 403, reason: '$method $path');
    }
  });
}
