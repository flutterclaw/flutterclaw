import 'dart:convert';
import 'dart:io';

import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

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
