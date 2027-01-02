import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/src/provider/profile.dart';
import 'package:fc_llm/src/transport/openai_chat.dart';
import 'package:fc_llm/src/transport/route_call.dart';
import 'package:test/test.dart';

import '../support/encoding.dart';
import '../support/fake_server.dart';
import '../support/fixtures.dart';
import '../support/harness.dart';

const _tool = ToolSpec(
  name: 'read_file',
  description: 'Reads a file.',
  parameters: {'type': 'object'},
);

/// What [host] gets back of an answer with thoughts, or of one that another model gave.
Future<JsonMap> _sentTo(
  String host,
  String model, {
  String id = 'custom',
  bool isLocal = false,
  bool isOwn = true,
  bool usesTools = true,
}) async {
  final provider = ProviderConfig(
    id: id,
    name: id,
    baseUrl: Uri.parse('https://$host/v1'),
    wire: WireFormat.openAiChat,
    isCustom: id == 'custom',
    isLocal: isLocal,
  );
  final ref = ModelRef(id, model);
  final thought = ReplayState(
    format: OpenAiChatTransport.formatName,
    host: provider.host,
    model: isOwn ? model : 'another',
    items: const [
      {
        'state': {'reasoning_content': 'Why'},
      },
    ],
  );
  final json = await body(
    RouteCall(
      request: ask(
        [ref],
        messages: usesTools
            ? conversation(replay: thought)
            : [
                LlmMessage.user('Hello'),
                LlmMessage(LlmRole.assistant, const [
                  TextPart('Hi.'),
                ], replay: thought),
                LlmMessage.user('And now?'),
              ],
      ),
      provider: provider,
      profile: profileOf(provider),
      model: ModelInfo(ref: ref, contextWindow: 200000),
    ),
  );
  final answer = json
      .objects('messages')
      .firstWhere((message) => message['role'] == 'assistant');
  return {
    for (final MapEntry(:key, :value) in answer.entries)
      if (key.startsWith('reasoning')) key: value,
  };
}

const _space = {'reasoning_content': ' '};

void main() {
  const content = {'reasoning_content': 'Why'};

  test('thoughts go back in the field that a server reads', () async {
    expect(await _sentTo('llm.example.com', 'glm-5.3'), content);
    expect(await _sentTo('opencode.ai', 'kimi-k3', id: 'opencode-go'), content);
    expect(await _sentTo('ollama.com', 'glm-5.3', id: 'ollama-cloud'), {
      'reasoning': 'Why',
    });
    expect(await _sentTo('192.168.1.5', 'qwen4', isLocal: true), {
      ...content,
      'reasoning': 'Why',
    });
  });

  test('a server that refuses the field does not get it', () async {
    for (final host in [
      'api.groq.com',
      'api.cerebras.ai',
      'api.sambanova.ai',
      'api.hunyuan.cloud.tencent.com',
      'api.openai.com',
      'api.mistral.ai',
    ]) {
      expect(await _sentTo(host, 'deepseek-r1'), isEmpty, reason: host);
    }
  });

  test('they stay with the model they came from', () async {
    expect(await _sentTo('llm.example.com', 'glm-5.3', isOwn: false), isEmpty);
  });

  test('who insists on them gets a space where there are none', () async {
    for (final (host, model) in [
      ('api.moonshot.ai', 'kimi-k3'),
      ('api.kimi.com', 'kimi-for-coding'),
      ('api.deepseek.com', 'deepseek-flash'),
      ('proxy.example.com', 'deepseek-v4.1-flash'),
      ('api.xiaomimimo.com', 'mimo-v3'),
      ('openrouter.ai', 'deepseek/deepseek-v4.1'),
      ('openrouter.ai', 'reflection/beam-contributor'),
    ]) {
      final sent = await _sentTo(host, model, isOwn: false);
      expect(sent, _space, reason: '$host $model');
    }
    // Who only sells Kimi takes it without, and this is another name.
    for (final model in ['kimi-k3', 'moonbeam-2']) {
      final sent = await _sentTo('llm.example.com', model, isOwn: false);
      expect(sent, isEmpty, reason: model);
    }
  });

  test('without tools only Beam insists', () async {
    Future<JsonMap> chat(String model) =>
        _sentTo('opencode.ai', model, isOwn: false, usesTools: false);
    expect(await chat('beam-contributor'), _space);
    expect(await chat('deepseek-v4.1-flash'), isEmpty);
  });

  group('over the wire', () {
    late FakeServer server;
    setUp(() async => server = await FakeServer.start());
    tearDown(() => server.close());

    final answer = Reply.sse(
      sse([
        chatChunk({'role': 'assistant', 'reasoning_content': 'A greeting.'}),
        chatChunk({'content': 'Hello.'}),
        chatChunk({}, finish: 'stop'),
      ], done: true),
    );

    Iterable<JsonMap> answersIn(Seen seen) => seen.json
        .objects('messages')
        .where((message) => message['role'] == 'assistant');

    /// Says hello with [ref], and then [count] more things with its answer.
    Future<List<Outcome>> talk(
      Harness harness,
      ModelRef ref, {
      int count = 1,
    }) async {
      final first = await harness.run(ask([ref], text: 'Hello'));
      return [
        first,
        for (var i = 0; i < count; i++)
          await harness.run(
            ask(
              [ref],
              messages: [
                LlmMessage.user('Hello'),
                first.completed.message,
                LlmMessage.user('What is the weather like?'),
              ],
              tools: const [_tool],
            ),
          ),
      ];
    }

    test('a model that insists answers the second message as well', () async {
      server.fallback = (seen) =>
          answersIn(seen).every(
            (message) => '${message['reasoning_content'] ?? ''}'.isNotEmpty,
          )
          ? answer
          : Reply.json({
              'error': {
                'message': 'An assistant turn is missing its reasoning',
                'type': 'invalid_request_error',
              },
            }, status: 400);
      final harness = Harness(
        providers: [providerAt(server.url, id: 'opencode-go')],
      );
      addTearDown(harness.close);
      final [_, second] = await talk(
        harness,
        const ModelRef('opencode-go', 'beam-contributor'),
      );
      expect(second.errors, isEmpty);
      expect(
        answersIn(server.seen.last).single['reasoning_content'],
        'A greeting.',
      );
    });

    for (final (name, status, refusal) in [
      (
        'in words',
        400,
        {
          'error': {
            'message':
                "'messages.1' : for 'role:assistant' the following must be "
                "satisfied[('messages.1' : property 'reasoning_content' is "
                'unsupported)]',
            'type': 'invalid_request_error',
          },
        },
      ),
      (
        'like FastAPI',
        422,
        {
          'detail': [
            {
              'type': 'extra_forbidden',
              'loc': ['body', 'messages', 1, 'assistant', 'reasoning_content'],
              'msg': 'Extra inputs are not permitted',
            },
          ],
        },
      ),
    ]) {
      test('a server that refuses the field $name is asked once', () async {
        server.fallback = (seen) =>
            answersIn(seen).any((it) => it.containsKey('reasoning_content'))
            ? Reply.json(refusal, status: status)
            : answer;
        final harness = Harness(
          providers: [providerAt(server.url, id: 'custom', isCustom: true)],
        );
        addTearDown(harness.close);
        final said = await talk(
          harness,
          const ModelRef('custom', 'strict-1'),
          count: 2,
        );
        expect(said.expand((it) => it.errors), isEmpty);
        // The first, the refused one, its repetition, and the one after it.
        expect(server.seen, hasLength(4));
      });
    }
  });
}
