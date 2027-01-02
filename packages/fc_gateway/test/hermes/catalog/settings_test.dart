import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'methods.dart';

void main() {
  late Methods catalog;
  late SessionRecord session;

  setUp(() async {
    catalog = await Methods.open();
    session = await catalog.phone.newSession();
  });

  AgentProfile agent() => catalog.phone.runtime.agents.defaultAgent;

  Future<JsonMap> set(String key, Object? value, [JsonMap more = const {}]) =>
      catalog.call('config.set', {'key': key, 'value': value, ...more});

  group('config.get', () {
    test('answers the keys clients read at boot', () async {
      for (final key in [
        'full',
        'mtime',
        'reasoning',
        'fast',
        'daybreak',
        'skin',
        'theme',
        'indicator',
        'details_mode',
        'approvals.mode',
        'project',
        'profile',
      ]) {
        await catalog.call('config.get', {'key': key});
      }
      expect(
        (await catalog.call('config.get', {'key': 'project'}))['cwd'],
        startsWith('/workspace'),
      );
    });

    test('answers the controls of a session', () async {
      for (final key in ['busy', 'verbose', 'yolo', 'show_reasoning']) {
        final answer = await catalog.call('config.get', {
          'key': key,
          'session_id': session.id,
        });
        expect(answer['scope'], 'session');
      }
    });

    test('refuses what it does not know', () async {
      for (final params in [
        {'key': 'model'},
        {'key': 'busy'},
        {'key': 'full', 'cwd': '/'},
        {'key': 'reasoning', 'session_id': 'nope'},
        <String, Object?>{},
      ]) {
        final error = await catalog.refused('config.get', params);
        expect(error.code, 4001, reason: '$params');
      }
    });
  });

  group('config.set', () {
    test('changes the approvals of the agent', () async {
      await set('approvals.mode', 'smart');
      expect(agent().approvalMode, ApprovalMode.smart);
      await set('yolo', '1', {'scope': 'global'});
      expect(agent().approvalMode, ApprovalMode.off);
    });

    test('sets the effort of one session or of the agent', () async {
      await set('reasoning', 'high', {'session_id': session.id});
      expect(
        catalog.phone.runtime.sessions.find(session.id)!.effort,
        ReasoningEffort.high,
      );
      expect(agent().effort, isNull);
      await set('reasoning', 'low', {
        'session_id': session.id,
        'scope': 'global',
      });
      expect(agent().effort, ReasoningEffort.low);
    });

    test(
      'a level that the model does not have is told as it is used',
      () async {
        await set('reasoning', 'max', {'session_id': session.id});
        expect(
          catalog.phone.runtime.sessions.find(session.id)!.effort,
          ReasoningEffort.max,
        );
        final answer = await catalog.call('config.get', {
          'key': 'reasoning',
          'session_id': session.id,
        });
        expect(answer['value'], 'high');
      },
    );

    test('keeps what only changes how a client looks', () async {
      await set('theme', 'dark');
      await set('display.in_app_tips', 'off');
      await set('details_mode.tools', 'hidden');
      final full = await catalog.call('config.get', {'key': 'full'});
      final display = (full['config']! as JsonMap)['display']! as JsonMap;
      expect(display['tui_theme'], 'dark');
      expect(display['in_app_tips'], isFalse);
      expect(display['sections'], {'tools': 'hidden'});
    });

    test('says so when the phone cannot do it', () async {
      for (final (key, value, reason) in [
        ('model', 'x', 'use_session_mutation_model'),
        ('busy', 'interrupt', 'unsupported_control'),
        ('show_reasoning', '0', 'unsupported_control'),
        ('yolo', '1', 'unsupported_control'),
        ('fast', 'fast', 'fast_unavailable'),
        ('personality', 'pirate', 'unknown_personality'),
        ('voice.voice_chat_mode', 'auto', 'unsupported_control'),
        ('something', '1', 'invalid_params'),
        ('theme', 'pink', 'invalid_params'),
      ]) {
        final error = await catalog.refused('config.set', {
          'key': key,
          'value': value,
          'session_id': session.id,
        });
        expect(error.message, reason, reason: key);
      }
    });

    test('is for who may change settings', () async {
      for (final params in [
        {'key': 'approvals.mode', 'value': 'off'},
        {'key': 'theme', 'value': 'dark'},
        {
          'key': 'reasoning',
          'value': 'low',
          'scope': 'global',
          'session_id': session.id,
        },
      ]) {
        final error = await catalog.refused(
          'config.set',
          params,
          Methods.guest,
        );
        expect(error.message, 'permission_denied', reason: '$params');
      }
      expect(agent().approvalMode, ApprovalMode.manual);
    });
  });

  test('config.show has no path of the phone', () async {
    final shown = await catalog.call('config.show');
    expect('$shown', isNot(contains(catalog.phone.home)));
  });

  group('models', () {
    test('are listed by configured provider', () async {
      final options = await catalog.call('model.options', {
        'session_id': session.id,
      });
      expect(options['providers'], isNotEmpty);
      final all = await catalog.call('model.options', {
        'include_unconfigured': true,
      });
      expect(
        (all['providers']! as List<Object?>).length,
        greaterThanOrEqualTo((options['providers']! as List<Object?>).length),
      );
    });

    test('say which of them see pictures', () async {
      final options = await catalog.call('model.options', {
        'session_id': session.id,
      });
      final provider =
          (options['providers']! as List<Object?>).first!
              as Map<String, Object?>;
      expect(provider['vision_models'], {'fake-model': true});
    });

    test('say how hard they can think', () async {
      final options = await catalog.call('model.options', {
        'session_id': session.id,
      });
      final abilities = options
          .objects('providers')
          .first
          .object('capabilities')!;
      expect(abilities['fake-model'], {
        'fast': false,
        'reasoning': true,
        'can_disable_reasoning': false,
        'reasoning_efforts': ['low', 'medium', 'high'],
      });
    });

    test('have a name and facts for people', () async {
      final options = await catalog.call('model.options', {
        'session_id': session.id,
      });
      final facts = options.objects('providers').first.object('model_facts')!;
      final info = catalog.phone.runtime.models.info(
        const ModelRef('fake', 'fake-model'),
      );
      expect(facts.object('fake-model'), {
        'name': ?info.name,
        'context_window': info.contextWindow,
        if (info.price case final price?) ...{
          'input_price': price.input,
          'output_price': price.output,
        },
      });
    });

    test('stay when the provider does not answer', () async {
      catalog.phone.model.media.onDiscover = () =>
          throw const LlmException(LlmFailure.network, 'Nobody is there.');
      final options = await catalog.call('model.options', {
        'session_id': session.id,
        'refresh': true,
      });
      final provider = options.objects('providers').first;
      expect(provider.strings('models'), ['fake-model']);
      expect(provider.containsKey('warning'), isFalse);
    });

    test('of a server that is off are none, and it can be set up', () async {
      await catalog.phone.runtime.config.patch({
        'providers': {
          'mine': {
            'enabled': false,
            'name': 'Mine',
            'base_url': 'https://llm.example.com/v1',
          },
        },
      });
      Future<JsonMap?> mine(JsonMap params) async =>
          (await catalog.call('model.options', params))
              .objects('providers')
              .where((provider) => provider['slug'] == 'mine')
              .firstOrNull;
      expect(await mine({'session_id': session.id}), isNull);
      final row = await mine({'include_unconfigured': true});
      expect(row?['name'], 'Mine');
      expect(row?['authenticated'], isFalse);
      expect(row?['models'], isEmpty);
      expect(row?['warning'], contains('on the phone'));
    });

    test('keys are saved and removed by the owner only', () async {
      final denied = await catalog.refused('model.save_key', {
        'slug': 'openai',
        'api_key': 'sk-test',
      }, Methods.guest);
      expect(denied.message, 'permission_denied');
      expect(
        (await catalog.refused('model.save_key', {
          'slug': 'nobody',
          'api_key': 'k',
        })).code,
        4002,
      );
      expect(
        (await catalog.refused('model.save_key', {
          'slug': 'openai',
          'api_key': ' ',
        })).code,
        4001,
      );
      expect(
        (await catalog.refused('model.disconnect', {'slug': 'nobody'})).code,
        4005,
      );
    });
  });

  test('setup says whether a conversation can start', () async {
    final status = await catalog.call('setup.status');
    expect(status['provider_configured'], isTrue);
    final check = await catalog.call('setup.runtime_check');
    expect(check['ok'], isTrue, reason: '$check');
    final other = await catalog.call('setup.runtime_check', {
      'provider': 'nobody',
    });
    expect(other['ok'], isFalse);
    expect(other['error'], contains('nobody'));
    expect((await catalog.call('onboarding.state'))['run'], isFalse);
  });
}
