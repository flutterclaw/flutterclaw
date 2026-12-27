import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:test/test.dart';

import '../support/encoding.dart';
import '../support/harness.dart';

void main() {
  test('OpenRouter with Claude', () async {
    final request = ask(
      const [ModelRef('openrouter', 'anthropic/claude-sonnet-5.6')],
      messages: conversation(),
      system: splitSystem,
      tools: const [readFile],
      sessionId: 's1',
      effort: ReasoningEffort.high,
      maxOutputTokens: 500,
      temperature: 0.5,
    );
    const marker = {'type': 'ephemeral'};
    final call = callTo('openrouter', request.models.first.model, request);
    expect(
      '${(await encode(call)).uri}',
      'https://openrouter.ai/api/v1/chat/completions',
    );
    expect(await body(call), {
      'model': 'anthropic/claude-sonnet-5.6',
      'messages': [
        {
          'role': 'system',
          'content': [
            {'type': 'text', 'text': 'S', 'cache_control': marker},
            {'type': 'text', 'text': 'C', 'cache_control': marker},
          ],
        },
        {
          'role': 'user',
          'content': [
            {'type': 'text', 'text': 'Read it'},
          ],
        },
        {
          'role': 'assistant',
          'content': [
            {'type': 'text', 'text': 'Sure.'},
          ],
          'tool_calls': [
            {
              'id': 'call|1',
              'type': 'function',
              'function': {'name': 'read_file', 'arguments': '{"path":"a"}'},
            },
          ],
        },
        {
          'role': 'tool',
          'tool_call_id': 'call|1',
          'content': [
            {'type': 'text', 'text': 'content', 'cache_control': marker},
          ],
        },
        {
          'role': 'user',
          'content': [
            {'type': 'text', 'text': 'And now?', 'cache_control': marker},
          ],
        },
      ],
      'tools': [
        {
          'type': 'function',
          'function': {
            'name': 'read_file',
            'description': readFile.description,
            'parameters': readFile.parameters,
          },
        },
      ],
      'stream': true,
      'stream_options': {'include_usage': true},
      'max_tokens': 500,
      'verbosity': 'high',
      'session_id': 's1',
    });
  });

  test('Anthropic', () async {
    final request = ask(
      const [ModelRef('anthropic', 'claude-sonnet-5-6')],
      messages: conversation(),
      system: splitSystem,
      tools: const [readFile],
      effort: ReasoningEffort.medium,
      temperature: 0.5,
      pacing: CachePacing.human,
    );
    const marker = {'type': 'ephemeral', 'ttl': '1h'};
    final call = callTo('anthropic', 'claude-sonnet-5-6', request);
    final sent = await encode(call);
    expect('${sent.uri}', 'https://api.anthropic.com/v1/messages');
    expect(sent.headers['anthropic-version'], '2026-10-21');
    expect(await body(call), {
      'model': 'claude-sonnet-5-6',
      'max_tokens': 128000,
      'system': [
        {'type': 'text', 'text': 'S', 'cache_control': marker},
        {'type': 'text', 'text': 'C', 'cache_control': marker},
      ],
      'tools': [
        {
          'name': 'read_file',
          'description': readFile.description,
          'input_schema': readFile.parameters,
          'eager_input_streaming': true,
        },
      ],
      'messages': [
        {
          'role': 'user',
          'content': [
            {'type': 'text', 'text': 'Read it'},
          ],
        },
        {
          'role': 'assistant',
          'content': [
            {'type': 'text', 'text': 'Sure.'},
            {
              'type': 'tool_use',
              'id': 'call_1',
              'name': 'read_file',
              'input': {'path': 'a'},
              'cache_control': marker,
            },
          ],
        },
        {
          'role': 'user',
          'content': [
            {
              'type': 'tool_result',
              'tool_use_id': 'call_1',
              'content': [
                {'type': 'text', 'text': 'content'},
              ],
            },
            {'type': 'text', 'text': 'And now?', 'cache_control': marker},
          ],
        },
      ],
      'thinking': {'type': 'adaptive', 'display': 'summarized'},
      'output_config': {'effort': 'medium'},
      'stream': true,
    });
  });

  test('OpenAI', () async {
    final request = ask(
      const [ModelRef('openai', 'gpt-6.2-sol')],
      messages: conversation(),
      system: splitSystem,
      tools: const [readFile],
      sessionId: 's1',
      effort: ReasoningEffort.none,
      maxOutputTokens: 5,
    );
    final call = callTo('openai', 'gpt-6.2-sol', request);
    expect(
      '${(await encode(call)).uri}',
      'https://api.openai.com/v1/responses',
    );
    expect(await body(call), {
      'model': 'gpt-6.2-sol',
      'instructions': 'S\n\nC',
      'input': [
        {
          'role': 'user',
          'content': [
            {'type': 'input_text', 'text': 'Read it'},
          ],
        },
        {
          'type': 'message',
          'role': 'assistant',
          'content': [
            {'type': 'output_text', 'text': 'Sure.'},
          ],
        },
        {
          'type': 'function_call',
          'call_id': 'call|1',
          'name': 'read_file',
          'arguments': '{"path":"a"}',
        },
        {
          'type': 'function_call_output',
          'call_id': 'call|1',
          'output': 'content',
        },
        {
          'role': 'user',
          'content': [
            {'type': 'input_text', 'text': 'And now?'},
          ],
        },
      ],
      'tools': [
        {
          'type': 'function',
          'name': 'read_file',
          'description': readFile.description,
          'strict': false,
          'parameters': readFile.parameters,
        },
      ],
      'store': false,
      'stream': true,
      // The model cannot stop thinking; "low" is its least.
      'reasoning': {'effort': 'low', 'summary': 'auto'},
      'include': ['reasoning.encrypted_content'],
      'max_output_tokens': 16,
      'prompt_cache_key': 's1',
    });
  });

  test('a ChatGPT plan', () async {
    final request = ask(
      const [ModelRef('chatgpt', 'gpt-6.2-sol')],
      messages: conversation(),
      tools: const [readFile],
      maxOutputTokens: 100,
    );
    final json = await body(
      callTo(
        'chatgpt',
        'gpt-6.2-sol',
        request,
        credential: const Credential(
          id: 'c',
          providerId: 'chatgpt',
          host: 'api.openai.com',
          kind: CredentialKind.oauth,
          secret: 't',
        ),
      ),
    );
    expect(json.containsKey('max_output_tokens'), isFalse);
    expect(json.objects('tools').single['type'], 'namespace');
    expect(
      json.objects('input').firstWhere((i) => i['type'] == 'function_call'),
      containsPair('namespace', 'flutterclaw'),
    );
  });

  test('Gemini', () async {
    final request = ask(
      const [ModelRef('gemini', 'gemini-3.8-flash')],
      messages: conversation(),
      system: splitSystem,
      tools: const [readFile],
      effort: ReasoningEffort.max,
      maxOutputTokens: 99999999,
    );
    final call = callTo('gemini', 'gemini-3.8-flash', request);
    expect(
      '${(await encode(call)).uri}',
      'https://generativelanguage.googleapis.com/v1beta/models/'
          'gemini-3.8-flash:streamGenerateContent?alt=sse',
    );
    expect(await body(call), {
      'systemInstruction': {
        'parts': [
          {'text': 'S'},
          {'text': 'C'},
        ],
      },
      'contents': [
        {
          'role': 'user',
          'parts': [
            {'text': 'Read it'},
          ],
        },
        {
          'role': 'model',
          'parts': [
            {'text': 'Sure.'},
            {
              'functionCall': {
                'id': 'call|1',
                'name': 'read_file',
                'args': {'path': 'a'},
              },
              'thoughtSignature': 'skip_thought_signature_validator',
            },
          ],
        },
        {
          'role': 'user',
          'parts': [
            {
              'functionResponse': {
                'id': 'call|1',
                'name': 'read_file',
                'response': {'output': 'content'},
              },
            },
            {'text': 'And now?'},
          ],
        },
      ],
      'tools': [
        {
          'functionDeclarations': [
            {
              'name': 'read_file',
              'description': readFile.description,
              'parametersJsonSchema': readFile.parameters,
            },
          ],
        },
      ],
      'generationConfig': {
        'maxOutputTokens': 65536,
        'thinkingConfig': {'includeThoughts': true, 'thinkingLevel': 'high'},
      },
    });
  });

  test('Bedrock', () async {
    final request = ask(
      const [ModelRef('bedrock', 'global.anthropic.claude-sonnet-5-6')],
      messages: conversation(),
      system: splitSystem,
      tools: const [readFile],
      maxOutputTokens: 1000,
    );
    const point = {
      'cachePoint': {'type': 'default'},
    };
    final call = callTo(
      'bedrock',
      'global.anthropic.claude-sonnet-5-6',
      request,
    );
    expect(await body(call), {
      'system': [
        {'text': 'S'},
        point,
        {'text': 'C'},
        point,
      ],
      'messages': [
        {
          'role': 'user',
          'content': [
            {'text': 'Read it'},
          ],
        },
        {
          'role': 'assistant',
          'content': [
            {'text': 'Sure.'},
            {
              'toolUse': {
                'toolUseId': 'call_1',
                'name': 'read_file',
                'input': {'path': 'a'},
              },
            },
            point,
          ],
        },
        {
          'role': 'user',
          'content': [
            {
              'toolResult': {
                'toolUseId': 'call_1',
                'content': [
                  {'text': 'content'},
                ],
              },
            },
            {'text': 'And now?'},
            point,
          ],
        },
      ],
      'toolConfig': {
        'tools': [
          {
            'toolSpec': {
              'name': 'read_file',
              'description': readFile.description,
              'inputSchema': {'json': readFile.parameters},
            },
          },
        ],
      },
      'inferenceConfig': {'maxTokens': 1000},
      'additionalModelRequestFields': {
        'thinking': {'type': 'adaptive', 'display': 'summarized'},
      },
    });
  });
}
