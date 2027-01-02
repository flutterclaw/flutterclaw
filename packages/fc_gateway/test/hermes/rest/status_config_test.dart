import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'rest_routes.dart';

void main() {
  late Rest rest;

  setUp(() async => rest = await Rest.open());

  group('health and status', () {
    test('health answers anyone and names no commit', () async {
      expect(await rest.get('/api/health'), {
        'ok': true,
        'version': '2.0.0',
        'displayVersion': '2.0.0',
        'commit': null,
        'auth_required': true,
      });
    });

    test('status tells a stranger how to sign in and no more', () async {
      final reply = await rest.send('GET', '/api/status', peer: Rest.stranger);
      final status = reply.json! as JsonMap;
      expect(status['auth_providers'], ['flutterclaw']);
      expect(status['auth_required'], isTrue);
      // What a client reads before it signs in, without anything of the owner.
      expect(status['gateway_platforms'], isEmpty);
      expect(status['config_version'], status['latest_config_version']);
      expect(status['can_update_hermes'], isFalse);
      expect(status['components'], {
        'gateway': {'status': 'ok', 'state': 'running'},
        for (final part in ['dashboard', 'storage', 'platforms'])
          part: {'status': 'ok'},
      });
      expect(status.keys, isNot(contains('install_id')));
      expect(status.keys, isNot(contains('profiles')));
      expect(status.keys, isNot(contains('active_sessions')));
    });

    test('a signed-in client learns the installation', () async {
      final status = await rest.get('/api/status');
      expect(status['install_id'], rest.phone.runtime.identity.installId);
      expect(status['profiles'], ['default']);
      expect(status['gateway_mode'], 'single');
    });

    test('a bad credential gets the public answer', () async {
      final reply = await rest.send(
        'GET',
        '/api/status',
        headers: {'authorization': 'Bearer wrong'},
        peer: Rest.stranger,
      );
      expect(reply.status, 200);
      expect(Rest.text(reply), isNot(contains('install_id')));
    });

    test('status never carries a path of the phone', () async {
      final text = Rest.text(await rest.send('GET', '/api/status'));
      expect(text, isNot(contains(rest.phone.home)));
    });
  });

  group('settings', () {
    test('are shown under the names of Hermes', () async {
      final config = await rest.get('/api/config');
      expect(config['model'], isNotEmpty);
      expect(config['approvals'], containsPair('mode', 'manual'));
      expect(config['web'], {'search_backend': ''});
      expect(config.keys, isNot(contains('providers')));
      expect(config.keys, isNot(contains('gateway')));
    });

    test('sending back what was read changes nothing', () async {
      final config = await rest.get('/api/config');
      final before = rest.phone.runtime.config.snapshot.hash;
      await rest.ok('PUT', '/api/config', body: {'config': config});
      expect(rest.phone.runtime.config.snapshot.hash, before);
    });

    test('are changed one at a time from a whole record', () async {
      final config = await rest.get('/api/config');
      (config['approvals']! as JsonMap)['mode'] = 'smart';
      (config['compression']! as JsonMap)['threshold'] = 0.7;
      await rest.ok('PUT', '/api/config', body: {'config': config});
      final runtime = rest.phone.runtime;
      expect(runtime.config.value('approvals.mode'), 'smart');
      expect(runtime.config.value('compression.threshold'), 0.7);
      expect(runtime.agents.defaultAgent.approvalMode, ApprovalMode.smart);
    });

    test('unknown keys refuse the whole write', () async {
      final reply = await rest.send(
        'PUT',
        '/api/config',
        body: {
          'config': {
            'approvals': {'mode': 'off'},
            'terminal': {'backend': 'docker'},
          },
        },
      );
      expect(reply.status, 400);
      expect(Rest.text(reply), contains('terminal.backend'));
      expect(rest.phone.runtime.config.value('approvals.mode'), 'manual');
    });

    test('wrong values are refused', () async {
      for (final config in [
        {
          'approvals': {'mode': 'sometimes'},
        },
        {
          'agent': {'max_turns': 0},
        },
        {
          'agent': {'max_turns': 'many'},
        },
        {
          'compression': {'enabled': 'yes'},
        },
        {'model': ''},
        {'model_context_length': 4096},
        {
          'fallback_providers': [
            {'provider': 'nobody', 'model': 'x'},
          ],
        },
      ]) {
        final reply = await rest.send(
          'PUT',
          '/api/config',
          body: {'config': config},
        );
        expect(reply.status, 400, reason: '$config: ${Rest.text(reply)}');
      }
    });

    test('a profile gets values of its own', () async {
      final runtime = rest.phone.runtime;
      await runtime.agents.create(const AgentDraft(name: 'Work', id: 'work'));
      await rest.ok(
        'PUT',
        '/api/config',
        query: {'profile': 'work'},
        body: {
          'config': {
            'agent': {'max_turns': 5},
          },
        },
      );
      expect(runtime.agents.find('work')!.maxTurns, 5);
      expect(runtime.agents.defaultAgent.maxTurns, 120);
      final config = await rest.get('/api/config', query: {'profile': 'work'});
      expect(config['agent'], {'max_turns': 5});
    });

    test('unset returns a value to its default', () async {
      await rest.phone.runtime.config.patch({
        'compression': {'threshold': 0.9},
      });
      await rest.ok(
        'PUT',
        '/api/config',
        body: {
          'config': <String, Object?>{},
          'unset': [
            ['compression', 'threshold'],
          ],
        },
      );
      expect(rest.phone.runtime.config.value('compression.threshold'), 0.5);
    });

    test('only administrators write', () async {
      rest.caller = Rest.guest;
      final reply = await rest.send(
        'PUT',
        '/api/config',
        body: {
          'config': {
            'approvals': {'mode': 'off'},
          },
        },
      );
      expect(reply.status, 403);
      expect(reply.json, {'detail': 'permission_denied'});
      expect(rest.phone.runtime.config.value('approvals.mode'), 'manual');
    });

    test('malformed writes get a validation answer', () async {
      for (final (bytes, status) in [
        ('', 422),
        ('[]', 422),
        ('{', 422),
        ('{"config": 1}', 422),
        ('{"config": {}, "unset": "x"}', 422),
        ('{"config": {}, "unset": [[1]]}', 422),
        ('{"config": {}, "profile": 3}', 422),
        ('{"config": {}, "profile": "nobody"}', 404),
        ('{"config": {}, "profile": "../x"}', 400),
      ]) {
        final reply = await rest.send(
          'PUT',
          '/api/config',
          bytes: bytes.codeUnits,
        );
        expect(reply.status, status, reason: '$bytes: ${Rest.text(reply)}');
      }
    });

    test('defaults and schema need no credential', () async {
      final defaults = await rest.get('/api/config/defaults');
      expect(defaults['approvals'], containsPair('timeout', 300));
      final schema = await rest.get('/api/config/schema');
      final fields = schema['fields']! as JsonMap;
      expect(fields['approvals.mode'], containsPair('type', 'select'));
      expect(schema['category_order'], contains('approvals'));
    });

    test('issues are empty when a model is set up', () async {
      expect(await rest.get('/api/config/issues'), {'issues': <Object?>[]});
    });
  });

  test('a model that trains on chats is asked about first', () async {
    final models = rest.phone.runtime.models;
    final before = models.defaultModel;
    Future<Map<String, Object?>> choose({bool? isAgreed}) async {
      final reply = await rest.send(
        'POST',
        '/api/model/set',
        body: {
          'scope': 'main',
          'provider': 'fake',
          'model': 'beam-contributor',
          'confirm_expensive_model': ?isAgreed,
        },
      );
      return reply.json! as Map<String, Object?>;
    }

    final asked = await choose();
    expect(asked['ok'], isFalse);
    expect(asked['confirm_required'], isTrue);
    expect(asked['confirm_message'], contains('train its models'));
    expect(models.defaultModel, before);
    expect((await choose(isAgreed: true))['ok'], isTrue);
    expect(models.defaultModel?.model, 'beam-contributor');
  });

  test('a client sends back the address it was told, but no other', () async {
    final models = rest.phone.runtime.models;
    final provider = models.providers.firstWhere((view) => view.id == 'fake');
    final model = (await models.modelsOf('fake')).last.ref.model;
    Future<int> choose(String address) async {
      final reply = await rest.send(
        'POST',
        '/api/model/set',
        body: {
          'scope': 'main',
          'provider': 'fake',
          'model': model,
          'base_url': address,
        },
      );
      return reply.status;
    }

    expect(await choose('${provider.baseUrl}'), 200);
    expect(models.defaultModel?.model, model);
    expect(await choose('http://elsewhere.test/v1'), 400);
  });
}
