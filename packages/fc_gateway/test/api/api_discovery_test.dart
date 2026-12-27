import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import 'gwa_harness.dart';

void main() {
  late Api api;
  setUp(() async => api = await Api.start());

  test('health needs no key and says who really answers', () async {
    for (final path in ['/health', '/v1/health', '/p/hermes/health']) {
      final reply = await api.get(path, key: '');
      expect(reply.status, 200, reason: path);
      expect(reply.json, {
        'status': 'ok',
        'platform': 'hermes-agent',
        'version': '2.0.0',
        'runtime': 'flutterclaw',
      });
    }
  });

  test('every other endpoint needs a key, refused as Hermes does', () async {
    const paths = [
      '/health/detailed',
      '/v1/models',
      '/v1/capabilities',
      '/api/model/options',
      '/v1/skills',
      '/v1/toolsets',
      '/api/sessions',
      '/v1/runs/run_x',
    ];
    const refusal = {
      'error': {
        'message': 'Invalid gateway API key (API_SERVER_KEY)',
        'type': 'gateway_auth_error',
        'code': 'gateway_auth_failed',
      },
    };
    for (final path in paths) {
      final none = await api.get(path, key: '');
      expect(none.status, 401, reason: path);
      expect(none.json, refusal);
    }
    final wrong = await api.get('/v1/models', key: 'fcgw_wrong');
    expect(wrong.status, 401);
    expect(wrong.json, refusal);
    // A key of the query string is not looked at here.
    final query = await api.get('/v1/models?token=${api.ownerKey}', key: '');
    expect(query.status, 401);
  });

  test('no route but health answers without a key', () async {
    final routes = api.module.routes;
    expect(routes.length, greaterThan(30));
    for (final route in routes) {
      final [method, pattern] = route.split(' ');
      if (const {'/health', '/v1/health'}.contains(pattern)) continue;
      final path = pattern.replaceAll(RegExp(r'\{\w+\}'), 'x');
      final reply = await api.send(method, path, key: '');
      expect(reply.status, 401, reason: route);
    }
  });

  test('a revoked key stops working at once', () async {
    final key = api.clients.createKey(label: 'short-lived');
    expect((await api.get('/v1/models', key: key.token)).status, 200);
    api.clients.rotateKey(key.client.id);
    expect((await api.get('/v1/models', key: key.token)).status, 401);
  });

  test('unknown paths, methods and profiles', () async {
    final missing = await api.get('/v1/nothing');
    expect((missing.status, missing.text), (404, '404: Not Found'));
    final method = await api.send('PUT', '/v1/models');
    expect(method.status, 405);
    expect(method.headers['allow'], 'GET');
    final profile = await api.get('/p/nobody/v1/models');
    expect(profile.status, 404);
    expect(profile.json, {
      'error': 'Unknown or unconfigured profile',
      'code': 'profile_unknown',
    });
    // The existence of a profile is not told to who has no key.
    expect((await api.get('/p/nobody/v1/models', key: '')).status, 401);
    expect((await api.get('/p/default/v1/models')).status, 200);
  });

  test('a web page from elsewhere cannot use the API', () async {
    final reply = await api.send(
      'GET',
      '/v1/models',
      headers: {'origin': 'http://evil.example'},
    );
    expect(reply.status, 403);
    expect(reply.headers, isNot(contains('access-control-allow-origin')));
  });

  test('the model list names the agent', () async {
    final reply = await api.get('/v1/models');
    final model = reply.json.objects('data').single;
    final name = api.phone.runtime.agents.defaultAgent.name;
    expect(reply.json.str('object'), 'list');
    expect(model.str('id'), name);
    expect(model.str('owned_by'), 'hermes');
  });

  test('capabilities are true for the one who asks', () async {
    final owner = (await api.get('/v1/capabilities')).json;
    expect(owner.str('object'), 'hermes.api_server.capabilities');
    expect(owner.str('platform'), 'hermes-agent');
    final features = owner.object('features')!;
    expect(features.object('runs_idempotency'), {
      'supported': true,
      'durable': true,
      'retention_seconds': 86400,
    });
    expect(features.flag('run_approval_response'), isTrue);
    for (final absent in [
      'jobs_admin',
      'admin_config_rw',
      'audio_api',
      'session_model_lock',
      'memory_write_api',
    ]) {
      expect(features.flag(absent), isFalse, reason: absent);
    }
    final peer = (await api.get('/v1/capabilities', key: api.peerKey)).json;
    expect(peer.object('features')!.flag('run_approval_response'), isFalse);
    expect(peer.object('features')!.flag('approval_events'), isFalse);
    expect(peer.object('endpoints'), isNot(contains('run_approval')));
  });

  test('every advertised endpoint exists', () async {
    final endpoints = (await api.get('/v1/capabilities')).json
        .object('endpoints')!;
    final routes = {
      for (final route in api.module.routes)
        route.replaceAll(RegExp(r'\{[^}]*\}'), '{}'),
    };
    for (final name in endpoints.keys) {
      final endpoint = endpoints.object(name)!;
      final path = endpoint.str('path')!.replaceAll(RegExp(r'\{[^}]*\}'), '{}');
      expect(routes, contains('${endpoint.str('method')} $path'), reason: name);
    }
  });

  test('detailed health reports readiness without paths', () async {
    final reply = await api.get('/health/detailed');
    expect(reply.json.str('status'), 'ok');
    expect(reply.json.str('gateway_state'), 'running');
    expect(reply.json.object('readiness')!.object('checks'), contains('model'));
    expect(reply.text, isNot(contains(api.phone.directory.path)));
  });

  test('model options list providers without secrets', () async {
    final reply = await api.get('/api/model/options');
    final current = reply.json
        .objects('providers')
        .singleWhere((provider) => provider.flag('is_current'));
    expect(current.str('slug'), 'fake');
    expect(current.flag('authenticated'), isTrue);
    expect(current.strings('models'), ['fake-model']);
    expect(reply.json.str('provider'), 'fake');
    expect(reply.text, isNot(contains('test-key')));
  });

  test('skills and toolsets have the shape of Hermes', () async {
    final skills = (await api.get('/v1/skills')).json;
    expect(skills.str('object'), 'list');
    for (final skill in skills.objects('data')) {
      expect(skill.keys, ['name', 'description', 'category']);
    }
    final toolsets = (await api.get('/v1/toolsets')).json;
    expect(toolsets.str('platform'), 'api_server');
    final first = toolsets.objects('data').first;
    expect(first.keys, [
      'name',
      'label',
      'description',
      'enabled',
      'configured',
      'tools',
    ]);
    final text = (await api.get('/v1/toolsets')).text;
    expect(text, isNot(contains(api.phone.directory.path)));
  });
}
