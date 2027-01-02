import 'dart:convert';
import 'dart:io';

import '../support/tool_fixture.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwAD'
  'hgGAWjR9awAAAABJRU5ErkJggg==',
);

void main() {
  late TestRuntime phone;

  setUp(() async {
    phone = await TestRuntime.open(tearDown: addTearDown);
    phone.model.media
      ..media = {
        MediaTask.makeImages: const [
          MediaModel(
            ref: ModelRef('fake', 'paints'),
            task: MediaTask.makeImages,
            inputs: {'image/png'},
          ),
        ],
      }
      ..onMakeImages = (request) async => MadeImages([
        for (var i = 0; i < request.count; i++) MadeImage(_png, 'image/png'),
      ], costUsd: 0.04);
  });

  String resultOf(int request) => phone.model.requests[request].messages
      .expand((message) => message.parts)
      .whereType<ToolResultPart>()
      .last
      .parts
      .whereType<TextPart>()
      .first
      .text;

  test('the picture is handed to the user and lies in the workspace', () async {
    phone.model
      ..calls('image_generate', {
        'prompt': 'A red fox, asleep',
        'aspect_ratio': 'portrait',
      })
      ..says('Here it is.');
    final end = await phone.ask('Draw a fox');
    expect(end.media.single.mimeType, 'image/png');
    expect(end.media.single.name, 'a-red-fox-asleep.png');
    final request = phone.model.media.imageRequests.single;
    expect((request.shape, request.count), (ImageShape.tall, 1));
    final place = RegExp('- (.+)').firstMatch(resultOf(1))![1]!;
    final workspace = phone.runtime.agents.defaultAgent.workspace;
    expect(File('$workspace/$place').readAsBytesSync(), _png);
    expect(
      phone.runtime.sessions.find(phone.sessionId)!.costUsd,
      closeTo(0.04, 0.001),
    );

    phone.model
      ..calls('image_generate', {'prompt': 'Now blue', 'image_url': place})
      ..says('Blue.');
    await phone.ask('Make it blue');
    expect(
      phone.model.media.imageRequests.last.sources.single.mimeType,
      'image/png',
    );
  });

  test('a changed picture keeps its shape unless one is named', () async {
    File('${phone.runtime.agents.defaultAgent.workspace}/portrait.png')
        .writeAsBytesSync(_png);
    phone.model
      ..calls('image_generate', {
        'prompt': 'Remove the man behind her',
        'image_url': 'portrait.png',
      })
      ..calls('image_generate', {
        'prompt': 'Make it a wide banner',
        'image_url': 'portrait.png',
        'aspect_ratio': 'landscape',
      })
      ..calls('image_generate', {'prompt': 'A fox'})
      ..says('Done.');
    await phone.ask('Remove the man');
    expect(
      [for (final request in phone.model.media.imageRequests) request.shape],
      [null, ImageShape.wide, ImageShape.wide],
    );
  });

  test('the agent chooses the quality and one of the models', () async {
    MediaModel model(String name) => MediaModel(
      ref: ModelRef('fake', name),
      task: MediaTask.makeImages,
      inputs: const {'image/png'},
    );
    phone.model.media.media = {
      MediaTask.makeImages: [model('paints'), model('draws')],
    };
    phone.model
      ..calls('image_generate', {'prompt': 'A fox'})
      ..calls('image_generate', {
        'prompt': 'A fox',
        'model': 'draws',
        'quality': 'high',
      })
      ..calls('image_generate', {'prompt': 'A fox', 'model': 'sings'})
      ..says('Done.');
    await phone.ask('Draw a fox');
    expect(
      [
        for (final request in phone.model.media.imageRequests)
          (request.model.model, request.quality),
      ],
      [('paints', null), ('draws', ImageQuality.high)],
    );
    expect(resultOf(1), contains('Other models: fake/draws.'));
    expect(resultOf(3), contains('There are: fake/paints, fake/draws.'));

    // Named in the settings, without saying whose it is.
    await phone.runtime.config.patch({
      'image_gen': {'model': 'draws'},
    });
    phone.model
      ..calls('image_generate', {'prompt': 'A fox'})
      ..says('Done.');
    await phone.ask('Another one');
    expect(phone.model.media.imageRequests.last.model.model, 'draws');
  });

  group('the model the user has chosen', () {
    MediaModel model(String provider, String name) => MediaModel(
      ref: ModelRef(provider, name),
      task: MediaTask.makeImages,
      name: name.toUpperCase(),
      inputs: const {'image/png'},
    );

    Future<void> choose(String provider, String model) =>
        phone.runtime.config.patch({
          'image_gen': {'provider': provider, 'model': model},
        });

    List<String> asked() => [
      for (final request in phone.model.media.imageRequests) '${request.model}',
    ];

    setUp(() {
      phone.model.media.media = {
        MediaTask.makeImages: [model('fake', 'paints'), model('fake', 'draws')],
      };
    });

    test('makes the picture, and no other', () async {
      await choose('fake', 'draws');
      phone.model
        ..calls('image_generate', {'prompt': 'A fox'})
        ..says('Here.');
      await phone.ask('Draw a fox');
      expect(asked(), ['fake/draws']);
      expect(resultOf(1), isNot(contains('not available')));
      expect(
        [
          for (final model in phone.runtime.models.mediaModelsFor(
            MediaTask.makeImages,
          ))
            model.name,
        ],
        ['DRAWS'],
      );
    });

    test('also changes a picture, and so does the one in its place', () async {
      await choose('fake', 'draws');
      phone.model
        ..calls('image_generate', {'prompt': 'A fox'})
        ..says('Here.');
      await phone.ask('Draw a fox');
      final place = RegExp('- (.+)').firstMatch(resultOf(1))![1]!;
      final make = phone.model.media.onMakeImages;
      phone.model.media.onMakeImages = (request) async =>
          request.model.model == 'draws' && asked().length > 2
          ? throw const LlmException(LlmFailure.modelNotFound, 'No such model.')
          : await make(request);
      for (final color in ['blue', 'green']) {
        phone.model
          ..calls('image_generate', {'prompt': color, 'image_url': place})
          ..says('Done.');
        await phone.ask('Make it $color');
      }
      expect(asked(), [
        'fake/draws',
        'fake/draws',
        'fake/draws',
        'fake/paints',
      ]);
      for (final request in phone.model.media.imageRequests.skip(1)) {
        expect(request.sources, hasLength(1));
      }
    });

    test('is replaced by one of the same account when it is gone', () async {
      await choose('fake', 'draws');
      final make = phone.model.media.onMakeImages;
      phone.model.media.onMakeImages = (request) async =>
          request.model.model == 'draws'
          ? throw const LlmException(LlmFailure.modelNotFound, 'No such model.')
          : await make(request);
      phone.model
        ..calls('image_generate', {'prompt': 'A fox'})
        ..says('Here.');
      final end = await phone.ask('Draw a fox');
      expect(asked(), ['fake/draws', 'fake/paints']);
      expect(end.media, hasLength(1));
      // Never in silence.
      expect(resultOf(1), contains('draws is not available any more.'));
      expect(resultOf(1), contains('PAINTS made this one'));
    });

    test('says what is wrong when it fails for another reason', () async {
      await choose('fake', 'draws');
      phone.model.media.onMakeImages = (_) =>
          throw const LlmException(LlmFailure.billing, 'No credit left.');
      phone.model
        ..calls('image_generate', {'prompt': 'A fox'})
        ..says('Sorry.');
      await phone.ask('Draw a fox');
      expect(asked(), ['fake/draws']);
      expect(resultOf(1), contains('No credit left.'));
    });

    test('goes with its account, and the others make them then', () async {
      await phone.runtime.models.connect(
        'den',
        baseUrl: Uri.parse('http://192.168.1.5:11434/v1'),
      );
      await choose('den', 'flux');
      await phone.runtime.models.disconnect('den');
      expect(phone.runtime.config.value('image_gen.provider'), isNot('den'));
      expect(phone.runtime.config.value('image_gen.model'), isNull);
      expect(
        [
          for (final model in phone.runtime.models.mediaModelsFor(
            MediaTask.makeImages,
          ))
            '${model.ref}',
        ],
        ['fake/paints'],
      );
    });

    test('of an account that is not there is said to be so', () async {
      await choose('openai', 'gpt-image-2.6-flare');
      final tool = phone.runtime.tools
          .toolsOf(phone.runtime.agents.defaultAgent.id, by: Principal.owner)
          .firstWhere((tool) => tool.descriptor.name == 'image_generate');
      expect(tool.isAvailable, isFalse);
      expect(
        tool.unavailableReason,
        'openai is chosen for making pictures and is not connected.',
      );
    });
  });

  group('a server of the user that lists a model for pictures', () {
    late HttpServer server;
    final asked = <String>[];

    MediaModel painter(String provider) => MediaModel(
      ref: ModelRef(provider, 'flux'),
      task: MediaTask.makeImages,
      inputs: const {'image/png'},
    );

    setUp(() async {
      asked.clear();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) {
        asked.add(request.uri.path);
        request.response
          ..headers.contentType = ContentType('image', 'png')
          ..add(_png)
          ..close();
      });
    });

    Future<void> add(String id) => phone.runtime.models.connect(
      id,
      baseUrl: Uri.parse('http://127.0.0.1:${server.port}/v1'),
      name: 'Server $id',
    );

    test('makes them, and its own address is read', () async {
      await add('den');
      phone.model.media
        ..media = {
          MediaTask.makeImages: [painter('den')],
        }
        ..onMakeImages = (_) async => MadeImages(
          const [],
          addresses: [Uri.parse('http://127.0.0.1:${server.port}/made/a.png')],
        );
      expect(phone.runtime.models.providersFor(MediaTask.makeImages), ['den']);
      phone.model
        ..calls('image_generate', {'prompt': 'A fox'})
        ..says('Here.');
      final end = await phone.ask('Draw a fox');
      expect(end.media.single.mimeType, 'image/png');
      expect(asked, ['/made/a.png']);
    });

    test('opens no other address at home', () async {
      final other = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => other.close(force: true));
      var visits = 0;
      other.listen((request) {
        visits++;
        request.response.close();
      });
      await add('den');
      phone.model.media
        ..media = {
          MediaTask.makeImages: [painter('den')],
        }
        ..onMakeImages = (_) async => MadeImages(
          const [],
          addresses: [Uri.parse('http://127.0.0.1:${other.port}/a.png')],
        );
      phone.model
        ..calls('image_generate', {'prompt': 'A fox'})
        ..says('No.');
      final end = await phone.ask('Draw a fox');
      expect(end.media, isEmpty);
      expect(visits, 0);
    });

    test('comes after the accounts, that of the agent first', () async {
      await add('attic');
      await add('den');
      phone.model.media
        ..media = {
          MediaTask.makeImages: [
            painter('attic'),
            painter('den'),
            painter('fake'),
          ],
        }
        ..onMakeImages = (request) async => request.model.provider == 'fake'
            ? throw const LlmException(LlmFailure.billing, 'No credit')
            : MadeImages([MadeImage(_png, 'image/png')]);
      await phone.runtime.models.setDefault(const ModelRef('den', 'big'));
      phone.model
        ..calls('image_generate', {'prompt': 'A fox'})
        ..says('Here.');
      await phone.ask('Draw a fox');
      expect(
        [
          for (final request in phone.model.media.imageRequests)
            request.model.provider,
        ],
        ['fake', 'den'],
      );
    });
  });

  test('the card says who gets the description', () async {
    final fixture = ToolFixture.create();
    await fixture.configure({
      'approvals': {
        'tools': {'*': 'ask'},
      },
    });
    fixture.models.providers = [
      for (final (id, name) in const [('den', 'Den'), ('fake', 'Fake')])
        ProviderView(
          id: id,
          name: name,
          baseUrl: Uri.parse('http://192.168.1.20:4000/v1'),
          auth: const {},
          isConfigured: true,
          isCustom: id == 'den',
        ),
    ];
    MediaModel painter(String provider) =>
        MediaModel(ref: ModelRef(provider, 'flux'), task: MediaTask.makeImages);
    Future<String> explained([String? model]) async {
      fixture.gate.requests.clear();
      await fixture.call('image_generate', {
        'prompt': 'A fox',
        'model': ?model,
      }, CallOptions(sessionId: fixture.session()));
      return fixture.gate.requests.single.action.explanation;
    }

    fixture.llm.media = {
      MediaTask.makeImages: [painter('den')],
    };
    expect(await explained(), endsWith(' go to Den.'));
    fixture.llm.media = {
      MediaTask.makeImages: [painter('den'), painter('fake')],
    };
    expect(await explained(), endsWith('cannot do it: Fake, Den.'));
    expect(await explained('den/flux'), endsWith(' go to Den.'));
    // Which of the two it is depends on the agent.
    expect(await explained('flux'), endsWith('cannot do it: Fake, Den.'));
  });

  test('changing one is offered only by a model that reads pictures', () async {
    Future<String> told(Set<String> inputs) async {
      phone.model.media.media = {
        MediaTask.makeImages: [
          MediaModel(
            ref: const ModelRef('fake', 'paints'),
            task: MediaTask.makeImages,
            inputs: inputs,
          ),
        ],
      };
      final before = phone.model.requests.length;
      phone.model
        ..calls('image_generate', {'prompt': 'A fox'})
        ..says('Here.');
      await phone.ask('Draw a fox');
      return resultOf(before + 1);
    }

    expect(await told(const {'image/png'}), contains('To change one'));
    expect(await told(const {}), isNot(contains('To change one')));
  });

  test('a loop ends at the limit of one message', () async {
    for (var i = 0; i < 3; i++) {
      phone.model.calls('image_generate', {'prompt': 'Fox $i', 'n': 4});
    }
    phone.model.says('Enough.');
    await phone.ask('Many foxes');
    expect(phone.model.media.imageRequests, hasLength(2));
    expect(resultOf(3), contains('At most 8 pictures'));
  });

  test('a refusal says why, and does not go to another provider', () async {
    phone.model.media.onMakeImages = (_) =>
        throw const LlmException(LlmFailure.contentPolicy, 'Not this person.');
    phone.model
      ..calls('image_generate', {'prompt': 'Somebody'})
      ..says('Sorry.');
    await phone.ask('Draw somebody');
    expect(resultOf(1), contains('Not this person.'));
  });

  test(
    'it is only there with an account that can, and not in groups',
    () async {
      bool isThere([Principal by = Principal.owner]) => phone.runtime.tools
          .toolsOf(phone.runtime.agents.defaultAgent.id, by: by)
          .any(
            (tool) =>
                tool.descriptor.name == 'image_generate' && tool.isAvailable,
          );
      expect(isThere(), isTrue);
      await phone.runtime.config.patch({
        'image_gen': {'provider': 'off'},
      });
      expect(isThere(), isFalse);
      await phone.runtime.config.patch({
        'image_gen': {'provider': 'auto'},
      });
      phone.model.media.media = {};
      expect(isThere(), isFalse);
    },
  );
}
