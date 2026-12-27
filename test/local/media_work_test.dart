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
      expect(setup.hasPhone, isFalse, reason: 'this is no Android');
    }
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
    await choose(sound, MediaChoice.never);
    expect(stored('stt'), containsPair('enabled', false));
    await choose(sound, MediaChoice.thisPhone);
    expect(stored('stt'), {'provider': 'local'});
    await choose(sound, MediaChoice.automatic);
    expect(stored('stt'), isEmpty);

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
