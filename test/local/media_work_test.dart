import 'dart:convert';
import 'dart:io';

import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/testing.dart' show FakeLlm;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/local/this_phone.dart';

import 'support.dart';

/// Has a model for sound and one for pictures. Runs in the isolate of the agent.
LlmBackend _ableModel({
  required ProviderDirectory providers,
  required CredentialStore credentials,
  required LlmEnvironment environment,
}) => FakeLlm()
  ..media = {
    for (final task in MediaTask.values)
      task: [MediaModel(ref: ModelRef('fake', task.name), task: task)],
  };

LlmBackend _twoPainters({
  required ProviderDirectory providers,
  required CredentialStore credentials,
  required LlmEnvironment environment,
}) => FakeLlm()
  ..media = {
    MediaTask.makeImages: const [
      MediaModel(
        ref: ModelRef('fake', 'paints'),
        task: MediaTask.makeImages,
        name: 'Paints Well',
        perImage: 0.04,
      ),
      MediaModel(ref: ModelRef('fake', 'draws'), task: MediaTask.makeImages),
    ],
  };

void main() {
  test('an account that can do it is offered once it is there', () async {
    final test = await TestPhone.start(llm: _ableModel);
    final media = test.now.mediaWork;
    expect(media.of(MediaTask.transcribe).value.providers, isEmpty);
    expect(media.of(MediaTask.transcribe).value.first, isNull);
    await test.now.accounts.connect('fake', key: 'sk-secret');
    for (final task in MediaTask.values) {
      final setup = await next(
        media.of(task),
        (setup) => setup.providers.isNotEmpty,
      );
      expect(setup.first, 'fake');
      expect(setup.chosen, MediaChoice.automatic);
      expect(setup.hasPhone, isFalse, reason: 'a computer cannot');
    }
  });

  test('the model of an account is chosen with it', () async {
    final test = await TestPhone.start(llm: _twoPainters);
    await test.now.accounts.connect('fake', key: 'sk-secret');
    const pictures = MediaTask.makeImages;
    final media = test.now.mediaWork;
    final setup = await next(
      media.of(pictures),
      (setup) => setup.offers.isNotEmpty,
    );
    expect(setup.offers, const [
      MediaOffer(
        provider: 'fake',
        id: 'paints',
        name: 'Paints Well',
        perImage: 0.04,
      ),
      MediaOffer(provider: 'fake', id: 'draws', name: 'Draws'),
    ]);
    expect(setup.inUse!.id, 'paints');
    await media.choose(pictures, const MediaChoice('fake'), model: 'draws');
    await next(media.of(pictures), (setup) => setup.inUse?.id == 'draws');
    // What the tool of the agent reads.
    final file = File('${test.files.home}/config.json');
    final stored = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    expect(stored['image_gen'], {'provider': 'fake', 'model': 'draws'});
    // The key goes, and with it the choice.
    await test.now.accounts.disconnect('fake');
    final after = await next(
      media.of(pictures),
      (setup) => setup.chosen == MediaChoice.automatic,
    );
    expect(after.inUse, isNull);
  });

  test('a choice is a setting that outlives the app', () async {
    final test = await TestPhone.start(
      llm: _ableModel,
      config: const {
        'image_gen': {'provider': 'openai', 'model': 'gpt-image-2'},
      },
    );
    Map<String, Object?> stored(String section) {
      final file = File('${test.files.home}/config.json');
      final all = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
      return all[section] as Map<String, Object?>? ?? const {};
    }

    Future<void> choose(MediaTask task, MediaChoice choice) async {
      final media = test.now.mediaWork;
      await media.choose(task, choice);
      await next(media.of(task), (setup) => setup.chosen == choice);
    }

    const sound = MediaTask.transcribe;
    await choose(sound, const MediaChoice('fake'));
    expect(stored('stt'), {'provider': 'fake'});
    await test.now.mediaWork.choose(
      sound,
      const MediaChoice('fake'),
      model: 'hears',
    );
    expect(stored('stt'), {
      'provider': 'fake',
      'fake': {'model': 'hears'},
    });
    await choose(sound, MediaChoice.never);
    expect(stored('stt'), containsPair('enabled', false));
    await choose(sound, MediaChoice.thisPhone);
    expect(stored('stt'), containsPair('provider', 'local'));
    await choose(sound, MediaChoice.automatic);
    expect(stored('stt').keys, ['fake'], reason: 'for when it is used again');

    const pictures = MediaTask.makeImages;
    await choose(pictures, const MediaChoice('openai'));
    expect(stored('image_gen'), containsPair('model', 'gpt-image-2'));
    await choose(pictures, const MediaChoice('fake'));
    expect(stored('image_gen'), {
      'provider': 'fake',
    }, reason: 'the model was one of the other company');
    await choose(pictures, MediaChoice.never);
    final again = await test.reopen();
    await next(
      again.mediaWork.of(pictures),
      (setup) => setup.chosen == MediaChoice.never,
    );
  });
}
