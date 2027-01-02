import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/src/catalog/discovery_parser.dart';
import 'package:fc_llm/src/catalog/model_table.dart';
import 'package:test/test.dart';

void main() {
  test('reads the list of OpenCode and keeps the models that chat', () {
    Map<String, Object?> model(String id, String type) => {
      'id': id,
      'type': type,
      'recommended_api': 'chat-completions',
      'limit': {'context': 1000000, 'output': 384000},
      'capabilities': {
        'tools': {'supported': true},
        'reasoning': {
          'effort': ['low', 'high'],
        },
      },
      'modalities': {
        'input': ['text', 'image/png', 'image/jpeg'],
      },
      'cost': {
        'text': {
          'input': {'price': 0.15},
          'output': {'price': 0.6},
        },
      },
    };
    final listed = readModelList({
      'data': [
        model('glm-5.3', 'chat'),
        model('jev-1.16', 'decision'),
        model('qwen3-embedding-8b', 'embedding'),
        model('beam-contributor-free', 'chat'),
      ],
    });
    expect(listed.map((m) => m.id), ['glm-5.3']);
    expect(listed.single.contextWindow, 1000000);
    expect(listed.single.maxOutput, 384000);
    expect(listed.single.supportsTools, isTrue);
    expect(listed.single.inputs, {'text', 'image'});
    expect(listed.single.price?.output, 0.6);
    expect(listed.single.efforts, hasLength(2));
  });

  test('what it says about training is kept, also in a table', () {
    final listed = readModelList({
      'data': [
        for (final (id, trains) in [('quiet', true), ('glm-5.3', false)])
          {
            'id': id,
            'type': 'chat',
            'recommended_api': 'chat-completions',
            'go': {'training': trains},
          },
      ],
    });
    final table = ModelTable(
      encodeTable({
        'opencode-go': [
          for (final model in listed)
            model.over(
              ModelInfo(
                ref: ModelRef('opencode-go', model.id),
                contextWindow: 200000,
              ),
            ),
        ],
      }),
    );
    final models = table.of('opencode-go');
    expect(models['quiet']!.trainsOnChats, isTrue);
    expect(models['glm-5.3']!.trainsOnChats, isFalse);
  });
}
