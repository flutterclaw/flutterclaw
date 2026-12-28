import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/src/hermes/methods/profiles_meta.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'rest_routes.dart';

void main() {
  late Rest rest;
  late ClawRuntime runtime;

  setUp(() async {
    rest = await Rest.open();
    runtime = rest.phone.runtime;
    await runtime.agents.create(const AgentDraft(name: 'Nova', id: 'nova'));
  });

  Future<List<(Object?, Object?)>> profiles() async {
    final list = (await rest.get('/api/profiles'))['profiles']! as List;
    return [
      for (final row in list.cast<JsonMap>()) (row['name'], row['is_default']),
    ];
  }

  Future<JsonMap> choose(String name) =>
      rest.ok('POST', '/api/profiles/active', body: {'name': name});

  test('names stay when another agent becomes the active one', () async {
    final session = await rest.phone.newSession(title: 'Garden');
    expect(await rest.get('/api/profiles/active'), {
      'active': 'default',
      'current': 'default',
    });
    expect(await choose('nova'), {'ok': true, 'active': 'nova'});

    expect(runtime.agents.defaultAgent.id, 'nova');
    expect(await rest.get('/api/profiles/active'), {
      'active': 'nova',
      'current': 'nova',
    });
    expect(await profiles(), [('default', true), ('nova', false)]);
    final row = await rest.get('/api/sessions/${session.id}');
    expect(row['profile'], 'default');
    await rest.ok(
      'PUT',
      '/api/profiles/default/soul',
      body: {'content': 'Be brief.'},
    );
    expect(
      await runtime.agents.readDocument('nova', AgentDocument.soul),
      isNot(contains('Be brief.')),
    );
  });

  test('the active profile can be deleted, the root profile not', () async {
    await choose('nova');
    await rest.ok('DELETE', '/api/profiles/nova');
    expect(runtime.agents.defaultAgent.id, 'default');
    expect(await profiles(), [('default', true)]);

    await runtime.agents.create(const AgentDraft(name: 'Otto', id: 'otto'));
    await choose('otto');
    final refused = await rest.send('DELETE', '/api/profiles/default');
    expect(refused.status, 400);
    expect(runtime.agents.find('default'), isNotNull);
  });

  test('a deleted first agent is replaced by the default one', () async {
    await choose('nova');
    await runtime.agents.delete('default');
    expect(await profiles(), [('nova', true)]);
    final session = await rest.phone.runtime.sessions.create(
      const NewSession(requestId: 'r1', agentId: 'nova', title: 'Kept'),
      by: Principal.owner,
    );
    final found = await rest.get(
      '/api/sessions/${session.id}',
      query: {'profile': 'default'},
    );
    expect(found['profile'], 'nova');
    expect((await rest.send('DELETE', '/api/profiles/nova')).status, 400);
  });

  test('an agent made by a client goes by the title it noted', () async {
    await runtime.agents.create(const AgentDraft(name: 'trips', id: 'trips'));
    ProfileNotes(runtime, 'trips').merge({
      'hermes-bots': {'title': 'Travel help'},
    }, null);
    final list = (await rest.get('/api/profiles'))['profiles']! as List;
    final rows = {
      for (final row in list.cast<JsonMap>())
        row['name']: (row['display_name'], row['bot_title']),
    };
    expect(rows['trips'], ('', 'Travel help'));
    expect(rows['nova'], ('Nova', ''));
  });

  test('the face of an agent is in its row', () async {
    await runtime.agents.create(
      const AgentDraft(name: 'Molty', id: 'molty', emoji: '🦞'),
    );
    final list = (await rest.get('/api/profiles'))['profiles']! as List;
    final faces = {
      for (final row in list.cast<JsonMap>())
        row['name']: row.object('ui_meta')?['emoji'],
    };
    expect(faces['molty'], '🦞');
  });
}
