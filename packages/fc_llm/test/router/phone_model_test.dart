import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/testing.dart';
import 'package:test/test.dart';

import '../support/harness.dart';

const ModelRef _model = ModelRef(phoneProviderId, 'gemini-nano');

PhoneModelState _open(
  String id, [
  PhoneModelReadiness readiness = PhoneModelReadiness.ready,
]) => PhoneModelState(
  id: id,
  name: 'Open $id',
  readiness: readiness,
  contextWindow: 4096,
  provider: downloadedProviderId,
);

ProviderConfig _phone(PhoneModel model) {
  final info = phoneProviderInfo(model.state!);
  return ProviderConfig(
    id: info.id,
    name: info.name,
    baseUrl: info.baseUrl,
    wire: info.wire,
    isLocal: true,
  );
}

Harness _harness(
  FakePhoneModel model, {
  List<ProviderConfig> others = const [],
  Duration silenceLimit = const Duration(seconds: 5),
}) {
  final harness = Harness(
    providers: [_phone(model), ...others],
    credentials: [],
    phoneModel: model,
    // It needs no network.
    environment: TestEnvironment(isOnline: false),
    silenceLimit: silenceLimit,
  );
  addTearDown(harness.close);
  return harness;
}

PhoneModelState _state({
  PhoneModelReadiness readiness = PhoneModelReadiness.ready,
  bool takesTools = true,
}) => PhoneModelState(
  id: 'gemini-nano',
  name: 'Gemini Nano',
  readiness: readiness,
  contextWindow: 4000,
  takesTools: takesTools,
);

void main() {
  group('models that were downloaded', () {
    late ProviderConfig own;
    late FakePhoneModel phone;
    late Harness harness;
    setUp(() {
      phone = FakePhoneModel()
        ..state = null
        ..downloadable = [_open('a', PhoneModelReadiness.missing), _open('b')];
      final info = downloadedProviderInfo(phone.downloadable);
      own = ProviderConfig(
        id: info.id,
        name: info.name,
        baseUrl: info.baseUrl,
        wire: info.wire,
        isLocal: true,
      );
      harness = Harness(
        providers: [own],
        credentials: [],
        phoneModel: phone,
        environment: TestEnvironment(isOnline: false),
      );
      addTearDown(harness.close);
    });

    test('answer by their name', () async {
      const model = ModelRef(downloadedProviderId, 'b');
      final outcome = await harness.run(ask([model]));
      expect(outcome.completed.model, model);
      expect(phone.requests.single.model, model);
    });

    test('are offered when they are here', () {
      final info = harness.router.knownProviders.singleWhere(
        (provider) => provider.id == downloadedProviderId,
      );
      expect(info.defaultModel, 'b');
      expect(info.isLocal, isTrue);
      final models = harness.router.catalog.modelsOf(downloadedProviderId);
      expect([for (final model in models) model.ref.model], ['b']);
      expect(models.single.contextWindow, 4096);
      expect(models.single.name, 'Open b');
    });

    test('a missing or unknown one says so', () async {
      for (final (id, code) in [
        ('a', phoneModelMissingCode),
        ('c', phoneModelNoneCode),
      ]) {
        final outcome = await harness.run(
          ask([ModelRef(downloadedProviderId, id)]),
        );
        expect(outcome.error.code, code);
        expect(outcome.error.provider, downloadedProviderId);
      }
    });

    test('one of them is enough for the check', () async {
      await harness.router.check(own);
      phone.downloadable = [_open('a', PhoneModelReadiness.missing)];
      await expectLater(
        harness.router.check(own),
        throwsA(
          isA<LlmException>().having(
            (error) => error.code,
            'code',
            phoneModelMissingCode,
          ),
        ),
      );
    });
  });

  group('pictures', () {
    late Directory folder;
    setUp(() {
      folder = Directory.systemTemp.createTempSync('fc_pictures');
      addTearDown(() => folder.deleteSync(recursive: true));
    });

    MediaPart file(String name, [String mimeType = 'image/jpeg']) {
      final path = '${folder.path}/$name';
      File(path).writeAsBytesSync([1]);
      return MediaPart(
        mimeType: mimeType,
        name: name,
        blob: BlobRef(path: path, sha256: name, bytes: 1),
      );
    }

    Future<List<PhoneModelTurn>> asked(
      List<LlmMessage> messages, {
      bool sees = true,
    }) async {
      final phone = FakePhoneModel()
        ..state = null
        ..downloadable = [
          PhoneModelState(
            id: 'eyes',
            name: 'Eyes',
            readiness: PhoneModelReadiness.ready,
            contextWindow: 8192,
            seesImages: sees,
            provider: downloadedProviderId,
          ),
        ];
      final info = downloadedProviderInfo(phone.downloadable);
      final harness = Harness(
        providers: [
          ProviderConfig(
            id: info.id,
            name: info.name,
            baseUrl: info.baseUrl,
            wire: info.wire,
            isLocal: true,
          ),
        ],
        credentials: [],
        phoneModel: phone,
      );
      addTearDown(harness.close);
      await harness.run(
        ask([const ModelRef(downloadedProviderId, 'eyes')], messages: messages),
      );
      return phone.requests.single.turns;
    }

    test('go by their files to a model that sees', () async {
      final photo = file('cat.jpg');
      final turns = await asked([
        LlmMessage(LlmRole.user, [const TextPart('What is this?'), photo]),
      ]);
      expect(turns.single.images, [photo.blob.path]);
      expect(turns.single.text, 'What is this?');
    });

    test('are only named to a model that does not see', () async {
      final turns = await asked([
        LlmMessage(LlmRole.user, [file('cat.jpg')]),
      ], sees: false);
      expect(turns.single.images, isEmpty);
      expect(turns.single.text, contains('cat.jpg'));
    });

    test('of another format, or gone, are only named', () async {
      final gone = file('gone.jpg');
      File(gone.blob.path).deleteSync();
      final turns = await asked([
        LlmMessage(LlmRole.user, [file('a.heic', 'image/heic'), gone]),
      ]);
      expect(turns.single.images, isEmpty);
      expect(turns.single.text, contains('gone.jpg'));
    });

    test('only the newest two are looked at', () async {
      final photos = [file('1.jpg'), file('2.jpg'), file('3.jpg')];
      final turns = await asked([
        for (final photo in photos) ...[
          LlmMessage(LlmRole.user, [photo]),
          const LlmMessage(LlmRole.assistant, [TextPart('Nice.')]),
        ],
        const LlmMessage(LlmRole.user, [TextPart('And now?')]),
      ]);
      expect(
        [for (final turn in turns) ...turn.images],
        [photos[1].blob.path, photos[2].blob.path],
      );
      expect(turns.first.text, contains('1.jpg'));
    });
  });

  test('it answers without a network and without a key', () async {
    final phone = FakePhoneModel()
      ..answers = const [
        [
          PhoneModelText('Hel'),
          PhoneModelText('lo.'),
          PhoneModelEnd(inputTokens: 20, outputTokens: 3),
        ],
      ];
    final outcome = await _harness(phone).run(ask([_model]));
    expect(outcome.text, 'Hello.');
    final end = outcome.completed;
    expect(end.message.text, 'Hello.');
    expect(end.finish, LlmFinish.stop);
    expect(end.usage.input, 20);
    expect(end.usage.output, 3);
    expect(end.model, _model);
    expect(phone.requests.single.system, 'Be kind.');
    expect(phone.requests.single.turns.single.text, 'Hello');
  });

  test('it is stopped when it only repeats itself', () async {
    const sentence = 'I look at the calendar again, and then I will answer. ';
    final phone = FakePhoneModel()
      ..answers = [
        List.filled(4000, const PhoneModelText(sentence)),
        [PhoneModelText(sentence * 40), const PhoneModelEnd(isCut: true)],
      ];
    final harness = _harness(phone);
    final endless = await harness.run(ask([_model]));
    expect(endless.completed.isLoop, isTrue);
    expect(endless.text.length, lessThan(20000));
    final cut = await harness.run(ask([_model]));
    expect(cut.completed.isLoop, isTrue);
  });

  test('its calls are handed over, and it reads the results', () async {
    final phone = FakePhoneModel()
      ..answers = const [
        [
          PhoneModelEnd(
            calls: [
              PhoneModelCall(
                id: '',
                name: 'read_file',
                argumentsJson: '{"path":"a"}',
              ),
            ],
          ),
        ],
      ];
    final harness = _harness(phone);
    final first = await harness.run(ask([_model], tools: [readFile]));
    expect(first.completed.finish, LlmFinish.toolCalls);
    final call = first.completed.message.toolCalls.single;
    expect(call.id, isNotEmpty);
    expect(call.argumentsJson, '{"path":"a"}');
    final tool = phone.requests.single.tools.single;
    expect(tool.name, 'read_file');
    expect(tool.parametersJson, contains('"required":["path"]'));

    phone.answers = const [
      [PhoneModelText('Done.'), PhoneModelEnd()],
    ];
    await harness.run(
      ask(
        [_model],
        tools: [readFile],
        messages: [
          LlmMessage.user('Read it'),
          LlmMessage.user('please'),
          first.completed.message,
          LlmMessage(LlmRole.tool, [
            ToolResultPart(
              callId: call.id,
              toolName: call.name,
              parts: const [TextPart('text')],
            ),
          ]),
        ],
      ),
    );
    final [question, calls, result] = phone.requests.last.turns;
    expect(question.text, 'Read it\n\nplease');
    expect(calls.calls.single.id, call.id);
    expect(result.role, LlmRole.tool);
    expect(result.text, 'text');
    expect(result.callId, call.id);
    expect(result.toolName, 'read_file');
  });

  test('one that takes no tools is told so and still talks', () async {
    final phone = FakePhoneModel(state: _state(takesTools: false));
    final harness = _harness(phone);
    final outcome = await harness.run(ask([_model], tools: [readFile]));
    expect(outcome.text, 'Hello.');
    expect(phone.requests.single.tools, isEmpty);
    expect(phone.requests.single.system, contains('You cannot use tools'));
    expect(harness.router.catalog.modelsOf(phoneProviderId), hasLength(1));
  });

  test('it is offered only on a phone that has it', () {
    final phone = FakePhoneModel();
    final harness = _harness(phone);
    Iterable<String> ids() => harness.router.knownProviders.map((p) => p.id);
    expect(ids(), contains(phoneProviderId));
    final info = harness.router.catalog.info(_model);
    expect(info.name, 'Gemini Nano');
    expect(info.contextWindow, 4000);
    expect(info.isEstimate, isFalse);
    phone.state = null;
    expect(ids(), isNot(contains(phoneProviderId)));
    expect(harness.router.catalog.modelsOf(phoneProviderId), isEmpty);
  });

  for (final (readiness, code) in [
    (PhoneModelReadiness.off, phoneModelOffCode),
    (PhoneModelReadiness.missing, phoneModelMissingCode),
    (PhoneModelReadiness.loading, phoneModelLoadingCode),
  ]) {
    test('while it is ${readiness.name} it is not asked', () async {
      final phone = FakePhoneModel(state: _state(readiness: readiness));
      final harness = _harness(phone);
      final outcome = await harness.run(ask([_model]));
      expect(outcome.error.failure, LlmFailure.notConfigured);
      expect(outcome.error.code, code);
      expect(phone.requests, isEmpty);
      await expectLater(
        harness.router.check(_phone(phone)),
        throwsA(isA<LlmException>().having((e) => e.code, 'code', code)),
      );
    });
  }

  test('Stop stops it', () async {
    final phone = FakePhoneModel()..isEndless = true;
    final cancel = CancelToken();
    final events = _harness(phone).router
        .generate(ask([_model], cancel: cancel));
    final outcome = Outcome.of(
      events.map((event) {
        if (event is TextDelta) cancel.cancel();
        return event;
      }),
    );
    expect((await outcome).error.failure, LlmFailure.cancelled);
    await pumpEventQueue();
    expect(phone.stopped, 1);
  });

  test('one that says nothing any more is given up', () async {
    final phone = FakePhoneModel()..isEndless = true;
    final harness = _harness(
      phone,
      silenceLimit: const Duration(milliseconds: 10),
    );
    final outcome = await harness.run(ask([_model]));
    expect(outcome.error.failure, LlmFailure.timeout);
    expect(outcome.error.partialText, 'Hello.');
  });

  test('a request for a large model is not handed to it', () async {
    final phone = FakePhoneModel();
    final harness = _harness(phone);
    final outcome = await harness.run(
      ask(const [ModelRef('gone', 'big'), _model], text: 'word ' * 5000),
    );
    expect(outcome.error.failure, LlmFailure.notConfigured);
    expect(phone.requests, isEmpty);

    final short = await harness.run(
      ask(const [ModelRef('gone', 'big'), _model]),
    );
    expect(short.text, 'Hello.');
  });
}
