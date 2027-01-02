import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:test/test.dart';

import '../support/encoding.dart';
import '../support/fake_server.dart';
import '../support/fixtures.dart';
import '../support/harness.dart';

void main() {
  late FakeServer server;

  setUp(() async => server = await FakeServer.start());
  tearDown(() => server.close());

  Harness harnessFor(
    String id, {
    WireFormat wire = WireFormat.openAiChat,
    List<Credential> Function(ProviderConfig provider)? keys,
    bool isCustom = false,
  }) {
    final provider = providerAt(
      server.url,
      id: id,
      wire: wire,
      isCustom: isCustom,
    );
    final harness = Harness(
      providers: [provider],
      credentials: keys?.call(provider),
    );
    addTearDown(harness.close);
    return harness;
  }

  MediaPart sound([String type = 'audio/ogg']) =>
      MediaPart(mimeType: type, blob: blob('voice', 'SOUND'));
  MediaPart picture() =>
      MediaPart(mimeType: 'image/png', blob: blob('picture', 'PIXELS'));

  Future<Transcription> write(
    Harness harness, {
    MediaPart? file,
    String? language,
    ModelRef? model,
    CancelToken? cancel,
  }) {
    final id = harness.store.credentials.firstOrNull?.providerId ?? 'custom';
    return harness.router.transcribe(
      TranscriptionRequest(
        model:
            model ??
            harness.router.mediaModels(id, MediaTask.transcribe).first.ref,
        sound: file ?? sound(),
        language: language,
        cancel: cancel ?? CancelToken(),
      ),
    );
  }

  Matcher fails(LlmFailure failure) => throwsA(
    isA<LlmException>().having((error) => error.failure, 'failure', failure),
  );

  group('A recording', () {
    test('is uploaded to OpenAI and priced by its length', () async {
      server.replies.add(
        Reply.json(const {
          'text': ' Hello there. ',
          'usage': {'type': 'duration', 'seconds': 60},
        }),
      );
      final result = await write(harnessFor('openai'), language: 'de');
      expect(result.text, 'Hello there.');
      expect(result.costUsd, closeTo(0.0045, 1e-9));
      final seen = server.seen.single;
      expect(seen.uri.path, '/v1/audio/transcriptions');
      expect(seen.headers['authorization'], startsWith('Bearer '));
      expect(seen.headers['content-type'], startsWith('multipart/form-data'));
      expect(seen.body, contains('gpt-transcribe'));
      expect(seen.body, contains('name="languages[]"'));
      expect(seen.body, contains('filename="recording.ogg"'));
      expect(seen.body, contains('SOUND'));
    });

    test('goes to Groq and Mistral the way they want it', () async {
      server.replies.addAll([
        Reply.json(const {'text': 'One', 'duration': 3600}),
        Reply.json(const {'text': 'Two'}),
      ]);
      final groq = await write(harnessFor('groq'), language: 'de');
      expect(groq.costUsd, closeTo(0.04, 1e-9));
      final mistral = await write(harnessFor('mistral'));
      expect(mistral.text, 'Two');
      expect(server.seen.first.body, contains('verbose_json'));
      expect(server.seen.first.body, contains('name="language"'));
      expect(server.seen.last.body, isNot(contains('response_format')));
    });

    test('goes to a server of the user without a key', () async {
      server.replies.add(Reply.json(const {'text': 'Home'}));
      final result = await write(
        harnessFor('custom', isCustom: true, keys: (_) => []),
        model: const ModelRef('custom', 'whisper-1'),
      );
      expect(result.text, 'Home');
      expect(server.seen.single.headers['authorization'], isNull);
    });

    test('is heard by a Gemini model', () async {
      server.fallback = (_) => Reply.sse(
        sse([
          {
            'candidates': [
              {
                'content': {
                  'role': 'model',
                  'parts': [
                    {'text': '(no speech)'},
                  ],
                },
                'finishReason': 'STOP',
              },
            ],
            'usageMetadata': {
              'promptTokenCount': 40,
              'candidatesTokenCount': 4,
            },
          },
        ]),
      );
      final result = await write(
        harnessFor('gemini', wire: WireFormat.gemini),
        file: sound('audio/aac'),
      );
      expect(result.text, isEmpty);
      expect(result.usage.input, 40);
      final body = server.seen.single.body;
      expect(body, contains('"mimeType":"audio/aac"'));
      expect(body, contains(base64Encode(utf8.encode('SOUND'))));
    });

    test('is tried with the next key, and once more when the server '
        'stumbles', () async {
      server.replies.addAll([
        Reply.json(const {
          'error': {'message': 'Bad key'},
        }, status: 401),
        Reply.json(const {
          'error': {'message': 'Oops'},
        }, status: 500),
        Reply.json(const {'text': 'There'}),
      ]);
      final harness = harnessFor(
        'openai',
        keys: (provider) => [
          keyFor(provider, id: 'old', secret: 'old-key-for-tests'),
          keyFor(provider, id: 'new', secret: 'new-key-for-tests'),
        ],
      );
      expect((await write(harness)).text, 'There');
      expect(
        [for (final seen in server.seen) seen.headers['authorization']],
        [
          'Bearer old-key-for-tests',
          'Bearer new-key-for-tests',
          'Bearer new-key-for-tests',
        ],
      );
    });

    test('does not go out with a ChatGPT plan, and errors keep keys '
        'secret', () async {
      final plan = harnessFor(
        'openai',
        keys: (provider) => [keyFor(provider, kind: CredentialKind.oauth)],
      );
      await expectLater(write(plan), fails(LlmFailure.notConfigured));
      expect(server.seen, isEmpty);
      server.replies.add(
        Reply.json(const {
          'error': {'message': 'No: secret-key-for-tests-0001'},
        }, status: 400),
      );
      await expectLater(
        write(harnessFor('groq')),
        throwsA(
          isA<LlmException>().having(
            (error) => '$error',
            'text',
            isNot(contains('secret-key')),
          ),
        ),
      );
    });

    test('stops at once', () async {
      server.replies.add(Reply.silence);
      final cancel = CancelToken();
      final work = write(harnessFor('openai'), cancel: cancel);
      final checked = expectLater(work, fails(LlmFailure.cancelled));
      await server.arrivals.first;
      cancel.cancel();
      await checked;
      await server.clientGone.future;
    });
  });

  group('An own server that refuses something beside the conversation', () {
    late FakeServer cloud;
    late Harness harness;

    setUp(() async {
      cloud = await FakeServer.start();
      addTearDown(cloud.close);
      Reply answer(String text) => Reply.sse(
        sse([
          {
            'choices': [
              {
                'index': 0,
                'delta': {'content': text},
                'finish_reason': 'stop',
              },
            ],
          },
        ]),
      );
      cloud.fallback = (_) => answer('cloud');
      server.fallback = (request) =>
          request.uri.path.endsWith('/chat/completions')
          ? answer('own')
          : Reply.json(const {
              'error': {
                'message':
                    'key not allowed to access model. This key can only '
                    "access models=['llama']. Tried to access dall-e-3",
                'type': 'key_model_access_denied',
                'code': '401',
              },
            }, status: 401);
      harness = Harness(
        providers: [
          providerAt(server.url, id: 'own', isCustom: true),
          providerAt(cloud.url, id: 'cloud', isCustom: true),
        ],
      );
      addTearDown(harness.close);
    });

    Future<String> whoAnswers() async {
      final events = await harness.router
          .generate(
            LlmRequest(
              models: const [ModelRef('own', 'llama'), ModelRef('cloud', 'x')],
              system: SystemPrompt.none,
              messages: const [
                LlmMessage(LlmRole.user, [TextPart('Hi')]),
              ],
              cancel: CancelToken(),
            ),
          )
          .toList();
      return events.whereType<LlmCompleted>().single.message.text;
    }

    Future<void> hear({required bool isGuess}) => harness.router.transcribe(
      TranscriptionRequest(
        model: const ModelRef('own', 'whisper-1'),
        sound: sound(),
        isGuess: isGuess,
        cancel: CancelToken(),
      ),
    );

    test('goes on with it after a guess, whatever it says', () async {
      final chats = server.fallback;
      server.fallback = (request) =>
          request.uri.path.endsWith('/chat/completions')
          ? chats(request)
          : Reply.json(const {
              'error': {'message': 'Unauthorized'},
            }, status: 401);
      await expectLater(hear(isGuess: true), fails(LlmFailure.auth));
      expect(harness.router.problemOf('own'), isNull);
      expect(await whoAnswers(), 'own');
      // Of a model that is known to be there it says something about the key.
      await expectLater(hear(isGuess: false), fails(LlmFailure.auth));
      expect(harness.router.problemOf('own'), isNotNull);
    });

    test('goes on with it when only the model for pictures is not for this '
        'key', () async {
      await expectLater(
        harness.router.makeImages(
          ImageRequest(
            model: const ModelRef('own', 'dall-e-3'),
            prompt: 'A cat',
            cancel: CancelToken(),
          ),
        ),
        fails(LlmFailure.modelEntitlement),
      );
      expect(harness.router.problemOf('own'), isNull);
      expect(await whoAnswers(), 'own');
    });
  });

  group('A picture', () {
    final pixels = base64Encode([1, 2, 3]);
    final listed = Reply.json({
      'data': [
        {'b64_json': pixels, 'media_type': 'image/webp'},
      ],
      'usage': {'input_tokens': 1000, 'output_tokens': 1000, 'cost': 0.5},
    });

    Future<MadeImages> make(
      Harness harness,
      String provider, {
      List<MediaPart> sources = const [],
      int count = 1,
    }) => harness.router.makeImages(
      ImageRequest(
        model: harness.router
            .mediaModels(provider, MediaTask.makeImages)
            .first
            .ref,
        prompt: 'A cat',
        shape: ImageShape.wide,
        sources: sources,
        count: count,
        cancel: CancelToken(),
      ),
    );

    test('is made by OpenAI, from words and from pictures', () async {
      server.fallback = (_) => Reply.json({
        'data': [
          {'b64_json': pixels},
        ],
        'usage': {'input_tokens': 1000, 'output_tokens': 1000},
      });
      final harness = harnessFor('openai');
      final made = await make(harness, 'openai', count: 2);
      expect(made.images.single.bytes, [1, 2, 3]);
      expect(made.costUsd, closeTo(0.038, 1e-9));
      expect(server.seen.last.uri.path, '/v1/images/generations');
      expect(server.seen.last.json['size'], '1536x1024');
      expect(server.seen.last.json['n'], 2);
      await make(harness, 'openai', sources: [picture()]);
      expect(server.seen.last.uri.path, '/v1/images/edits');
      expect(
        server.seen.last.json.objects('images').single['image_url'],
        startsWith('data:image/png;base64,'),
      );
    });

    test('is made by any server with the interface of OpenAI', () async {
      server.fallback = (_) => Reply.json({
        'data': [
          {'url': 'https://pictures.example/a.png'},
          {'url': 'file:///etc/passwd'},
        ],
      });
      for (final id in ['custom', 'groq']) {
        final harness = harnessFor(id);
        final ref = ModelRef(id, 'flux');
        expect(harness.router.mediaModels(id, MediaTask.makeImages), isEmpty);
        expect(harness.router.mediaModel(ref, MediaTask.makeImages), isNotNull);
        final made = await harness.router.makeImages(
          ImageRequest(
            model: ref,
            prompt: 'A cat',
            quality: ImageQuality.high,
            cancel: CancelToken(),
          ),
        );
        expect(made.images, isEmpty);
        expect(made.addresses, [Uri.parse('https://pictures.example/a.png')]);
        expect(server.seen.last.uri.path, '/v1/images/generations');
        expect(server.seen.last.json['model'], 'flux');
        // Most servers refuse a word they do not know.
        expect(server.seen.last.json, isNot(contains('quality')));
        expect(server.seen.last.json['response_format'], 'b64_json');
      }
    });

    group('is asked for in the words of the model', () {
      Future<MadeImages> ask(
        String model, {
        int count = 1,
        ImageQuality? quality = ImageQuality.high,
      }) => harnessFor('custom').router.makeImages(
        ImageRequest(
          model: ModelRef('custom', model),
          prompt: 'A cat',
          shape: ImageShape.wide,
          quality: quality,
          count: count,
          cancel: CancelToken(),
        ),
      );

      setUp(
        () => server.fallback = (_) => Reply.json({
          'data': [
            {'url': 'data:image/png;base64,$pixels'},
          ],
        }),
      );

      test('dall-e-3, one request for each', () async {
        final made = await ask('openai/dall-e-3', count: 2);
        expect(made.images, hasLength(2));
        expect(made.images.first.bytes, [1, 2, 3]);
        expect(server.seen, hasLength(2));
        final sent = server.seen.first.json;
        expect(sent['n'], 1);
        expect(sent['size'], '1792x1024');
        expect(sent['quality'], 'hd');
        expect(sent['response_format'], 'b64_json');
        await ask('dall-e-3', quality: ImageQuality.low);
        expect(server.seen.last.json['quality'], 'standard');
      });

      test('dall-e-2, which makes squares', () async {
        await ask('dall-e-2', count: 2);
        final sent = server.seen.single.json;
        expect((sent['n'], sent['size']), (2, '1024x1024'));
        expect(sent, isNot(contains('quality')));
      });

      test('gpt-image, which refuses response_format', () async {
        await ask('openai/gpt-image-1');
        final sent = server.seen.single.json;
        expect(sent['quality'], 'high');
        expect(sent, isNot(contains('response_format')));
      });

      for (final (status, error) in const [
        // As FastAPI says it.
        (
          422,
          {
            'detail': [
              {
                'loc': ['body', 'response_format'],
                'msg': "Input should be 'url' or 'base64'",
                'type': 'literal_error',
              },
            ],
          },
        ),
        (
          400,
          {
            'error': {
              'message': 'Unsupported value.',
              'param': 'response_format',
            },
          },
        ),
      ]) {
        test('and again when $status does not name the word', () async {
          server.replies.add(Reply.json(error, status: status));
          final made = await ask('my-pictures');
          expect(made.images, hasLength(1));
          expect(server.seen, hasLength(2));
          expect(server.seen.last.json, isNot(contains('response_format')));
        });
      }

      test(
        'and not again when the server stumbles or knows no such word',
        () async {
          server.fallback = (_) => Reply.json(const {
            'error': {'message': 'Unsupported size.'},
          }, status: 400);
          await expectLater(ask('gpt-image-1'), fails(LlmFailure.formatError));
          expect(server.seen, hasLength(1));
          await expectLater(ask('flux'), fails(LlmFailure.formatError));
          expect(server.seen, hasLength(3));
        },
      );

      test('with the pictures to change in a form', () async {
        Future<Seen> change(List<MediaPart> sources) async {
          await harnessFor('custom').router.makeImages(
            ImageRequest(
              model: const ModelRef('custom', 'flux'),
              prompt: 'Make it blue',
              sources: sources,
              cancel: CancelToken(),
            ),
          );
          return server.seen.last;
        }

        final one = await change([picture()]);
        expect(one.uri.path, '/v1/images/edits');
        expect(one.headers['content-type'], startsWith('multipart/form-data'));
        for (final part in const [
          'name="model"\r\n\r\nflux',
          'name="prompt"\r\n\r\nMake it blue',
          'name="n"\r\n\r\n1',
          'name="size"\r\n\r\n1024x1024',
          'name="response_format"\r\n\r\nb64_json',
          'name="image"; filename="picture-1.png"',
          'content-type: image/png\r\n',
          'PIXELS',
        ]) {
          expect(one.body, contains(part));
        }

        server.replies.add(
          Reply.json(const {'detail': 'No such field.'}, status: 422),
        );
        final two = await change([picture(), picture()]);
        expect(server.seen, hasLength(3));
        expect('name="image[]"'.allMatches(two.body), hasLength(2));
        expect(two.body, isNot(contains('response_format')));
      });

      test('and again without a word the server refuses', () async {
        server.replies.add(
          Reply.json(const {
            'error': {
              'message': "Unknown parameter: 'response_format'.",
              'type': 'invalid_request_error',
            },
          }, status: 400),
        );
        final made = await ask('my-pictures');
        expect(made.images, hasLength(1));
        expect(server.seen, hasLength(2));
        expect(server.seen.last.json, isNot(contains('response_format')));
        expect(server.seen.last.json['prompt'], 'A cat');
      });
    });

    test('keeps its shape when it is changed and none is named', () async {
      Future<String> change(
        Harness harness,
        String provider, {
        String? model,
        int pictures = 1,
      }) async {
        await harness.router.makeImages(
          ImageRequest(
            model: model == null
                ? harness.router
                      .mediaModels(provider, MediaTask.makeImages)
                      .first
                      .ref
                : ModelRef(provider, model),
            prompt: 'Without the man behind her',
            shape: null,
            sources: [for (var i = 0; i < pictures; i++) picture()],
            cancel: CancelToken(),
          ),
        );
        return server.seen.last.body;
      }

      server.fallback = (_) => listed;
      for (final body in [
        await change(harnessFor('openrouter'), 'openrouter'),
        await change(harnessFor('openai'), 'openai'),
        await change(
          harnessFor('xai', wire: WireFormat.openAiResponses),
          'xai',
        ),
        await change(harnessFor('custom'), 'custom', model: 'gpt-image-1'),
        await change(harnessFor('custom'), 'custom', model: 'flux'),
      ]) {
        expect(body, contains('Without the man behind her'));
        expect(body, isNot(anyOf(contains('aspect_ratio'), contains('size'))));
      }
      // It only makes squares, and xAI wants to know it for several.
      expect(
        await change(harnessFor('custom'), 'custom', model: 'dall-e-2'),
        contains('1024x1024'),
      );
      expect(
        await change(
          harnessFor('xai', wire: WireFormat.openAiResponses),
          'xai',
          pictures: 2,
        ),
        contains('"aspect_ratio":"16:9"'),
      );

      server.fallback = (_) => Reply.json({
        'candidates': [
          {
            'content': {
              'parts': [
                {
                  'inlineData': {'mimeType': 'image/png', 'data': pixels},
                },
              ],
            },
          },
        ],
      });
      expect(
        await change(harnessFor('gemini', wire: WireFormat.gemini), 'gemini'),
        isNot(contains('imageConfig')),
      );
    });

    test('is made by OpenRouter, one request for each', () async {
      server.fallback = (_) => listed;
      final made = await make(
        harnessFor('openrouter'),
        'openrouter',
        count: 2,
        sources: [picture()],
      );
      expect(made.images, hasLength(2));
      expect(made.images.first.mimeType, 'image/webp');
      expect(made.costUsd, 1);
      expect(server.seen, hasLength(2));
      expect(server.seen.first.uri.path, '/v1/images');
      expect(server.seen.first.json['aspect_ratio'], '16:9');
      expect(server.seen.first.json.objects('input_references'), hasLength(1));
    });

    test('is made by xAI', () async {
      server.fallback = (_) => Reply.json({
        'data': [
          {'b64_json': pixels, 'mime_type': 'image/jpeg'},
        ],
        'usage': {'cost_in_usd_ticks': 400000000},
      });
      final harness = harnessFor('xai', wire: WireFormat.openAiResponses);
      final made = await make(harness, 'xai', sources: [picture()]);
      expect(made.images.single.mimeType, 'image/jpeg');
      expect(made.costUsd, closeTo(0.04, 1e-9));
      expect(server.seen.single.uri.path, '/v1/images/edits');
      expect(server.seen.single.json['response_format'], 'b64_json');
      expect(server.seen.single.json.object('image'), isNotNull);
    });

    test('is made by Gemini, or refused with success', () async {
      server.replies.addAll([
        Reply.json({
          'candidates': [
            {
              'content': {
                'parts': [
                  {
                    'thought': true,
                    'inlineData': {'mimeType': 'image/png', 'data': 'AAAA'},
                  },
                  {
                    'inlineData': {'mimeType': 'image/png', 'data': pixels},
                  },
                ],
              },
              'finishReason': 'STOP',
            },
          ],
        }),
        Reply.json(const {
          'promptFeedback': {'blockReason': 'PROHIBITED_CONTENT'},
        }),
      ]);
      final harness = harnessFor('gemini', wire: WireFormat.gemini);
      final made = await make(harness, 'gemini', sources: [picture()]);
      expect(made.images.single.bytes, [1, 2, 3]);
      final sent = server.seen.single;
      expect(sent.uri.path, endsWith(':generateContent'));
      expect(sent.headers['x-goog-api-key'], isNotEmpty);
      expect(sent.body, contains('"aspectRatio":"16:9"'));
      await expectLater(
        make(harness, 'gemini'),
        fails(LlmFailure.contentPolicy),
      );
    });
  });

  test('providers without such models have none', () {
    for (final id in ['anthropic', 'deepseek', 'bedrock', 'chatgpt']) {
      final harness = harnessFor(id);
      for (final task in MediaTask.values) {
        expect(harness.router.mediaModels(id, task), isEmpty, reason: id);
      }
    }
  });

  test('every model for media work has a name for people', () {
    for (final id in ['openai', 'gemini', 'openrouter', 'xai', 'groq']) {
      final harness = harnessFor(id);
      for (final task in MediaTask.values) {
        for (final model in harness.router.mediaModels(id, task)) {
          expect(model.name, matches('^[A-Z]'), reason: '${model.ref}');
          expect(model.name, isNot(contains('/')), reason: '${model.ref}');
          expect(harness.router.mediaModel(model.ref, task)!.name, model.name);
        }
      }
    }
  });
}
