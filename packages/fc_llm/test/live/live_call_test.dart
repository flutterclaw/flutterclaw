import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:test/test.dart';

import '../support/fake_live_server.dart';
import '../support/harness.dart';

void main() {
  late FakeLiveServer server;
  late Harness harness;

  setUp(() async {
    server = await FakeLiveServer.start();
    final provider = providerAt(
      server.url,
      id: 'gemini',
      wire: WireFormat.gemini,
    );
    harness = Harness(
      providers: [provider],
      credentials: [
        keyFor(provider),
        keyFor(provider, id: 'second', secret: 'secret-key-for-tests-0002'),
      ],
    );
  });
  tearDown(() async {
    harness.close();
    await server.close();
  });

  Future<(LiveSession, StreamIterator<LiveEvent>)> call({
    List<String> models = const ['gemini-4-live'],
    List<LlmMessage> Function()? history,
    String? language,
    CancelToken? cancel,
  }) async {
    final session = await harness.router.openLive(
      LiveRequest(
        models: [for (final model in models) ModelRef('gemini', model)],
        system: 'Be kind.',
        history: history ?? () => const [],
        tools: const [readFile],
        voice: 'Kore',
        language: language,
        cancel: cancel ?? CancelToken(),
      ),
    );
    addTearDown(session.close);
    final events = StreamIterator(session.events);
    return (session, events);
  }

  Future<T> next<T extends LiveEvent>(StreamIterator<LiveEvent> events) async {
    while (await events.moveNext()) {
      if (events.current case final T event) return event;
    }
    throw StateError('The call ended without $T');
  }

  Matcher fails(LlmFailure failure) => throwsA(
    isA<LlmException>().having((error) => error.failure, 'failure', failure),
  );

  final sound = Uint8List.fromList([1, 2, 3, 4]);

  test('A call says who it is, how it speaks and what it can do', () async {
    await call(language: 'de-DE');
    final line = server.lines.single;
    expect(
      line.uri.path,
      '/ws/google.ai.generativelanguage.v1beta.GenerativeService'
      '.BidiGenerateContent',
    );
    expect(line.uri.hasQuery, isFalse, reason: 'A key in it would be logged');
    expect(line.headers['x-goog-api-key'], 'secret-key-for-tests-0001');
    expect(line.setup, {
      'model': 'models/gemini-4-live',
      'generationConfig': {
        'responseModalities': ['AUDIO'],
        'speechConfig': {
          'voiceConfig': {
            'prebuiltVoiceConfig': {'voiceName': 'Kore'},
          },
          'languageCode': 'de-DE',
        },
      },
      'systemInstruction': {
        'parts': [
          {'text': 'Be kind.'},
        ],
      },
      'tools': [
        {
          'functionDeclarations': [
            {
              'name': 'read_file',
              'description': 'Reads a file.',
              'parametersJsonSchema': readFile.parameters,
              'behavior': 'BLOCKING',
            },
          ],
        },
      ],
      'sessionResumption': <String, Object?>{},
      'contextWindowCompression': {'slidingWindow': <String, Object?>{}},
      'inputAudioTranscription': <String, Object?>{},
      'outputAudioTranscription': <String, Object?>{},
    });
  });

  group('What was said before', () {
    List<LlmMessage> history() => [
      LlmMessage.user('My cat is called Mia.'),
      LlmMessage.assistant('Nice name.'),
    ];

    test('is given as turns that are not answered', () async {
      await call(history: history);
      expect(await server.lines.single.waitFor('clientContent'), {
        'turns': [
          {
            'role': 'user',
            'parts': [
              {'text': 'My cat is called Mia.'},
            ],
          },
          {
            'role': 'model',
            'parts': [
              {'text': 'Nice name.'},
            ],
          },
        ],
        'turnComplete': false,
      });
    });

    test('is announced where the model asks for that', () async {
      await call(models: ['gemini-3.8-live'], history: history);
      final line = server.lines.single;
      expect(line.setup['historyConfig'], {
        'initialHistoryInClientContent': true,
      });
      final content = await line.waitFor('clientContent');
      expect(content['turnComplete'], isTrue);
      expect(content.objects('turns'), hasLength(2));
    });

    test('is one note where a model has no turns of its own', () async {
      await call(models: ['gemini-live-1'], history: history);
      final line = server.lines.single;
      expect(line.setup, isNot(contains('historyConfig')));
      final content = await line.waitFor('clientContent');
      final turn = content.objects('turns').single;
      expect(turn['role'], 'user');
      expect(
        turn.objects('parts').single['text'],
        allOf(contains('User: My cat is called Mia.'), contains('Do not')),
      );
      expect(content['turnComplete'], isFalse);
    });
  });

  test('Sound, words and the end of an answer arrive with its price', () async {
    final (session, events) = await call();
    final line = server.lines.single;
    session.hear(sound);
    expect(await line.waitFor('realtimeInput'), {
      'audio': {
        'data': base64Encode(sound),
        'mimeType': 'audio/pcm;rate=16000',
      },
    });
    line
      ..content({
        'inputTranscription': {'text': 'How are you?'},
      })
      ..speak([5, 6])
      ..content({
        'outputTranscription': {'text': 'Fine.'},
      })
      ..send({
        'serverContent': {'turnComplete': true},
        'usageMetadata': {
          'promptTokenCount': 1000,
          'responseTokenCount': 100,
          'promptTokensDetails': [
            {'modality': 'AUDIO', 'tokenCount': 400},
            {'modality': 'TEXT', 'tokenCount': 600},
          ],
          'responseTokensDetails': [
            {'modality': 'AUDIO', 'tokenCount': 100},
          ],
        },
      });
    expect((await next<LiveHeard>(events)).text, 'How are you?');
    expect((await next<LiveSound>(events)).pcm, [5, 6]);
    expect((await next<LiveSaid>(events)).text, 'Fine.');
    final end = await next<LiveAnswered>(events);
    expect(end.usage.input, 1000);
    expect(end.usage.output, 100);
    expect(
      end.costUsd,
      closeTo((400 * 3 + 600 * .75 + 100 * 12) / 1000000, 1e-12),
    );
  });

  test('A tool is called, and its result goes back under its id', () async {
    final (session, events) = await call();
    final line = server.lines.single
      ..send({
        'toolCall': {
          'functionCalls': [
            {
              'id': 'f1',
              'name': 'read_file',
              'args': {'path': 'a.md'},
            },
          ],
        },
      });
    final calls = (await next<LiveCalls>(events)).calls;
    expect(calls.single.name, 'read_file');
    expect(jsonDecode(calls.single.argumentsJson), {'path': 'a.md'});
    session.answer(const [
      ToolResultPart(
        callId: 'f1',
        toolName: 'read_file',
        parts: [TextPart('Hello')],
      ),
    ]);
    expect(await line.waitFor('toolResponse'), {
      'functionResponses': [
        {
          'id': 'f1',
          'name': 'read_file',
          'response': {'output': 'Hello'},
        },
      ],
    });
  });

  test('The result of a call that was interrupted is only told', () async {
    final (session, events) = await call();
    final line = server.lines.single
      ..send({
        'toolCall': {
          'functionCalls': [
            {'id': 'f1', 'name': 'read_file', 'args': <String, Object?>{}},
          ],
        },
      })
      ..send({
        'toolCallCancellation': {
          'ids': ['f1'],
        },
      });
    await next<LiveInterrupted>(events);
    session.answer(const [
      ToolResultPart(
        callId: 'f1',
        toolName: 'read_file',
        parts: [TextPart('Hello')],
      ),
    ]);
    final content = await line.waitFor('clientContent');
    expect(content['turnComplete'], isFalse);
    expect(jsonEncode(content), contains('read_file: Hello'));
    expect(line.messages.where((m) => m.containsKey('toolResponse')), isEmpty);
  });

  test('A connection the server ends is changed between two answers', () async {
    final (session, events) = await call();
    final first = server.lines.single
      ..content({
        'outputTranscription': {'text': 'One moment.'},
      })
      ..send({
        'sessionResumptionUpdate': {'newHandle': 'h1', 'resumable': true},
      })
      ..send({
        'goAway': {'timeLeft': '50s'},
      });
    await next<LiveSaid>(events);
    expect(server.lines, hasLength(1), reason: 'It is still speaking');
    first.content({'turnComplete': true});
    final second = await server.line(1);
    expect(second.setup['sessionResumption'], {'handle': 'h1'});
    await first.isOver;
    session.hear(sound);
    await second.waitFor('realtimeInput');
    second.content({'turnComplete': true});
    // Neither side of the conversation hears of it.
    await next<LiveAnswered>(events);
    expect(await events.moveNext(), isTrue);
    expect(events.current, isA<LiveAnswered>());
  });

  test('A lost connection goes on with what was written down', () async {
    final past = <LlmMessage>[];
    final (session, events) = await call(history: () => past);
    server.lines.single.send({
      'toolCall': {
        'functionCalls': [
          {'id': 'f1', 'name': 'read_file', 'args': <String, Object?>{}},
        ],
      },
    });
    await next<LiveCalls>(events);
    past.add(LlmMessage.user('Read the file.'));
    await server.lines.single.hangUp(1011, 'Internal error encountered.');
    await next<LiveLost>(events);
    session.hear(sound);
    await next<LiveBack>(events);
    final line = server.lines.last;
    expect(jsonEncode(await line.waitFor('clientContent')), contains('Read'));
    expect(await line.waitFor('realtimeInput'), contains('audio'));
    // The new connection knows nothing of the call.
    session.answer(const [
      ToolResultPart(
        callId: 'f1',
        toolName: 'read_file',
        parts: [TextPart('Hello')],
      ),
    ]);
    await line.waitForCount(4);
    expect(jsonEncode(line.messages.last), contains('read_file: Hello'));
    expect(line.messages.last.object('realtimeInput'), contains('text'));
  });

  test('A state the server forgot is replaced by the history', () async {
    final (_, events) = await call(
      history: () => [LlmMessage.user('My cat is called Mia.')],
    );
    server.onSetup = (line) =>
        line.setup.object('sessionResumption')!.containsKey('handle')
        ? unawaited(line.hangUp(1007, 'Invalid session handle.'))
        : line.accept();
    final first = server.lines.single
      ..send({
        'sessionResumptionUpdate': {'newHandle': 'old', 'resumable': true},
      })
      ..content({
        'inputTranscription': {'text': 'Hm.'},
      });
    await next<LiveHeard>(events);
    await first.hangUp(1011);
    await next<LiveBack>(events);
    expect(server.lines, hasLength(3));
    expect(
      jsonEncode(await server.lines.last.waitFor('clientContent')),
      contains('Mia'),
    );
  });

  test('A key that is refused gives way to the next one', () async {
    server.onSetup = (line) =>
        line.headers['x-goog-api-key'] == 'secret-key-for-tests-0002'
        ? line.accept()
        : unawaited(
            line.hangUp(
              1007,
              'API key not valid. Please pass a valid API key.',
            ),
          );
    await call();
    expect(server.lines, hasLength(2));
    expect(harness.router.problemOf('gemini')?.needsSignIn, isTrue);
  });

  test('Without a key that works the call fails and shows no key', () async {
    server.onSetup = (line) => unawaited(
      line.hangUp(1007, 'API key not valid: ${line.headers['x-goog-api-key']}'),
    );
    await expectLater(
      call(),
      throwsA(
        isA<LlmException>()
            .having((error) => error.failure, 'failure', LlmFailure.auth)
            .having((error) => '$error', 'text', isNot(contains('secret-key'))),
      ),
    );
  });

  test('A model the account does not have gives way to the next', () async {
    server.onSetup = (line) => line.setup['model'] == 'models/gemini-live-1'
        ? unawaited(
            line.hangUp(
              1008,
              'models/gemini-live-1 is not found for API version v1beta, or is '
              'not supported for bidiGenerateContent.',
            ),
          )
        : line.accept();
    final (session, _) = await call(models: ['gemini-live-1', 'gemini-4-live']);
    expect(session.model.model, 'gemini-4-live');
  });

  test('A language the model does not know is left out', () async {
    server.onSetup = (line) => jsonEncode(line.setup).contains('languageCode')
        ? unawaited(line.hangUp(1007, 'Unsupported language code'))
        : line.accept();
    final (session, _) = await call(language: 'xx-XX');
    expect(session.model.model, 'gemini-4-live');
    expect(server.lines, hasLength(2));
  });

  test('A server that is busy is asked again after a wait', () async {
    server.onSetup = (line) => server.lines.isEmpty
        ? unawaited(line.hangUp(1011, 'The service is overloaded.'))
        : line.accept();
    await call();
    expect(harness.waits, [const Duration(milliseconds: 500)]);
  });

  test('A call that cannot come back says why, once', () async {
    final (_, events) = await call();
    server.onSetup = (line) => unawaited(line.hangUp(1011, 'Internal error'));
    await server.lines.single.hangUp(1011, 'Internal error');
    await next<LiveLost>(events);
    await expectLater(events.moveNext(), fails(LlmFailure.serverError));
    expect(await events.moveNext(), isFalse);
  });

  test('Cancelling hangs up, and a cancelled call never opens', () async {
    final cancel = CancelToken();
    final (_, events) = await call(cancel: cancel);
    cancel.cancel();
    await server.lines.single.isOver;
    expect(await events.moveNext(), isFalse);
    await expectLater(call(cancel: cancel), fails(LlmFailure.cancelled));
    expect(server.lines, hasLength(1));
  });

  test('Closing the app hangs up', () async {
    final (_, events) = await call();
    harness.router.close();
    await server.lines.single.isOver;
    expect(await events.moveNext(), isFalse);
  });

  test('A microphone that is off says so', () async {
    final (session, _) = await call();
    session
      ..hear(sound)
      ..stopHearing()
      ..stopHearing();
    final line = server.lines.single;
    await line.waitForCount(3);
    expect(line.messages.last['realtimeInput'], {'audioStreamEnd': true});
    session.hear(sound);
    await line.waitForCount(4);
    expect(line.messages.last.object('realtimeInput'), contains('audio'));
  });

  test('Only models for calls are offered', () {
    final router = harness.router;
    expect(router.liveModels('gemini').first.ref.model, 'gemini-live-1');
    expect(router.liveModels('unknown'), isEmpty);
    LiveModel? known(String id) => router.liveModel(ModelRef('gemini', id));
    expect(known('gemini-5-live')?.name, 'gemini-5-live');
    expect(known('gemini-4-live-translate'), isNull);
    expect(known('gemini-live-duplex-1'), isNull);
    expect(known('gemini-3.8-flash'), isNull);
  });
}
