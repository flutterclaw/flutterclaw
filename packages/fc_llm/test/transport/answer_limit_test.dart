import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:test/test.dart';

import '../support/encoding.dart';
import '../support/fake_server.dart';
import '../support/fixtures.dart';
import '../support/harness.dart';

void main() {
  Future<JsonMap> sent(String model, {Uri? server, ModelInfo? knownAs}) => body(
    callTo(
      'openrouter',
      model,
      ask([ModelRef('openrouter', model)], maxOutputTokens: 500),
      server: server,
      knownAs: knownAs,
    ),
  );
  final own = Uri.parse('https://gateway.example/v1');

  group('the field of the limit on a server of one\'s own', () {
    for (final model in [
      ...['gpt-5', 'gpt-6.2-sol', 'openai/gpt-5-mini', 'o1', 'o3-mini'],
      ...['azure/o4-mini', 'GPT-5.4'],
    ]) {
      test('is the new one for $model', () async {
        final json = await sent(model, server: own);
        expect(json['max_completion_tokens'], 500);
        expect(json.containsKey('max_tokens'), isFalse);
      });
    }
    for (final model in ['gpt-6o', 'gpt-4.1', 'o3x', 'my-o3', 'llama-5']) {
      test('is the usual one for $model', () async {
        final json = await sent(model, server: own);
        expect(json['max_tokens'], 500);
        expect(json.containsKey('max_completion_tokens'), isFalse);
      });
    }

    test('and everywhere else it is the one of the provider', () async {
      expect((await sent('openai/gpt-5'))['max_tokens'], 500);
    });
  });

  test('a limit is never above what the model can write', () async {
    final json = await sent(
      'small',
      knownAs: const ModelInfo(
        ref: ModelRef('openrouter', 'small'),
        contextWindow: 32000,
        maxOutput: 300,
      ),
    );
    expect(json['max_tokens'], 300);
  });

  test('a server that only knows the other field is asked with that one, and '
      'from then on at once', () async {
    final server = await FakeServer.start();
    addTearDown(server.close);
    server.fallback = (request) => request.json.containsKey('max_tokens')
        ? Reply.json(const {
            'error': {
              'message':
                  "Unsupported parameter: 'max_tokens' is not supported with "
                  "this model. Use 'max_completion_tokens' instead.",
              'type': 'invalid_request_error',
              'param': 'max_tokens',
              'code': 'unsupported_parameter',
            },
          }, status: 400)
        : Reply.sse(chatAnswer('Hi'));
    final harness = Harness(providers: [providerAt(server.url, id: 'one')]);
    addTearDown(harness.close);
    final request = ask(const [ModelRef('one', 'sol')], maxOutputTokens: 500);
    expect((await harness.run(request)).text, 'Hi');
    expect(server.seen, hasLength(2));
    expect(server.seen.last.json['max_completion_tokens'], 500);
    expect((await harness.run(request)).text, 'Hi');
    expect(server.seen, hasLength(3));
  });

  test('a server that knows neither is not asked for ever', () async {
    final server = await FakeServer.start();
    addTearDown(server.close);
    server.fallback = (request) => Reply.json({
      'error': {
        'message':
            'Unrecognized request argument supplied: '
            '${request.json.keys.singleWhere((key) => key.startsWith('max_'))}',
      },
    }, status: 400);
    final harness = Harness(providers: [providerAt(server.url, id: 'one')]);
    addTearDown(harness.close);
    final outcome = await harness.run(
      ask(const [ModelRef('one', 'sol')], maxOutputTokens: 500),
    );
    expect(outcome.errors.single, isA<LlmException>());
    expect(server.seen, hasLength(2));
  });
}
