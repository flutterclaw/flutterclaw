import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:test/test.dart';

import 'legacy_home.dart';
import 'support.dart';

/// Which model answers after the update, and what changes it.
void main() {
  const glm = ModelRef('openrouter', 'z-ai/glm-5.3');
  const flash = ModelRef('gemini', 'gemini-3.8-flash');
  const newer = ModelRef('fake', 'newer');

  late UpdatedPhone phone;

  /// Version 1 wrote the name of a model into every agent, mostly the same as
  /// for everybody.
  JsonMap agent(String id, String name, String model) => {
    'id': id,
    'name': name,
    'emoji': '🤖',
    'workspace_path': 'agents/$id',
    'model_name': model,
    'temperature': 0.7,
    'max_tokens': 8192,
    'max_tool_iterations': 20,
    'restrict_to_workspace': true,
    'created_at': legacyIso(DateTime.utc(2026, 3, 1)),
    'last_used_at': legacyIso(DateTime.utc(2026, 12, 20)),
    'is_default': id == 'a1',
  };

  setUp(() {
    phone = UpdatedPhone();
    phone.legacy.config({
      'agents': {
        'defaults': {'workspace': 'workspace', 'model_name': 'GLM'},
      },
      'model_list': [
        {
          'model_name': 'GLM',
          'model': 'openrouter/z-ai/glm-5.3',
          'provider': 'openrouter',
        },
        {
          'model_name': 'Gemini Flash',
          'model': 'gemini-3.8-flash',
          'provider': 'google',
        },
      ],
      'provider_credentials': {
        'openrouter': {'api_key': 'key-of-a-test-0001'},
        'google': {'api_key': 'key-of-a-test-0002'},
      },
      'agent_profiles': [
        agent('a1', 'Luna', 'GLM'),
        agent('a2', 'Chef', 'Gemini Flash'),
        agent('a3', 'Nova', 'GLM'),
      ],
      'active_agent_id': 'a1',
    });
  });

  test(
    'another default model is for all agents that had the old one',
    () async {
      final runtime = await phone.update();
      Map<String, ModelRef?> models() => {
        for (final agent in runtime.agents.all)
          agent.name: runtime.models.modelOf(agent),
      };
      expect(models(), {'Luna': glm, 'Chef': flash, 'Nova': glm});

      await runtime.models.connect('fake', apiKey: 'test-key');
      await runtime.models.setDefault(newer);
      expect(models(), {'Luna': newer, 'Chef': flash, 'Nova': newer});
      // What answers in place of the model of an agent goes with it.
      expect(
        {
          for (final agent in runtime.agents.all)
            agent.name: runtime.models.standInsOf(agent, models()[agent.name]!),
        },
        {
          'Luna': [flash],
          'Chef': [glm],
          'Nova': [flash],
        },
      );
    },
  );

  test('a conversation keeps the model that was chosen for it', () async {
    final chosen = phone.legacy.transcript('webchat:a1')..user('Hi');
    final usual = phone.legacy.transcript('webchat:a3')..user('Hello');
    phone.legacy.index([
      chosen.entry('webchat:a1', model: 'Gemini Flash'),
      usual.entry('webchat:a3'),
    ]);
    final runtime = await phone.update();
    await runtime.models.connect('fake', apiKey: 'test-key');
    await runtime.models.setDefault(newer);
    Future<ModelRef> answering(String preview) async {
      final chat = sessionsOf(runtime)
          .singleWhere((it) => it.preview == preview);
      await ask(runtime, chat.id, 'Go on');
      return phone.model.requests.last.models.first;
    }

    expect(await answering('Hi'), flash);
    expect(await answering('Hello'), newer);
  });
}
