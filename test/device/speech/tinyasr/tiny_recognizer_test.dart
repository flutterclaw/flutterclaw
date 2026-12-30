import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_native/fc_native.dart' show NativeErrorCode, NativeException;
import 'package:fc_native/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/speech.dart';
import 'package:flutterclaw/app/state/preferences.dart';
import 'package:flutterclaw/device/speech/phone_speech.dart';
import 'package:flutterclaw/device/speech/sound.dart';
import 'package:flutterclaw/device/speech/tinyasr/model_store.dart';
import 'package:flutterclaw/device/speech/tinyasr/packs.dart';
import 'package:flutterclaw/device/speech/tinyasr/tiny_asr.dart';
import 'package:flutterclaw/device/speech/tinyasr/tiny_recognizer.dart';
import 'package:flutterclaw/device/speech/voice_engine.dart';

import '../../manual_timers.dart';
import '../fakes.dart';
import 'bench.dart';

void main() {
  late Directory home;
  late ModelServer server;
  late FakeRecognizer system;
  late FakeEar ear;
  late FakeLine line;
  late FakeSession session;
  late ManualTimers timers;
  late SoundDesk sound;
  late TinyAsr tiny;
  late PhoneSpeech speech;

  setUp(() async {
    home = await Directory.systemTemp.createTemp('recognizer');
    server = await ModelServer.start();
    final pack = TinyAsrPack(server.offer('es.tzf', 'hola'), 'es');
    system = FakeRecognizer();
    ear = FakeEar();
    line = FakeLine();
    session = FakeSession();
    timers = ManualTimers();
    sound = SoundDesk(() async => session);
    tiny = TinyAsr(
      ear: ear,
      store: ModelStore(
        home,
        voice: server.offer('voice.onnx', 'voice'),
        connect: server.connect,
      ),
      isOn: Preferences.inMemory().flag('on', or: false),
      language: () => 'es',
      languageChanges: const Stream.empty(),
      temporary: home.path,
      packFor: (language) => language == 'es' ? pack : null,
      timers: timers.call,
    );
    speech = PhoneSpeech(
      voice: FakeVoice(),
      recognizer: ChosenRecognizer(
        system: system,
        tiny: tiny,
        line: line,
        sound: sound,
        timers: timers.call,
      ),
      sound: sound,
      choice: () => const VoiceChoice(language: 'es'),
      languages: () async => const [],
      offline: () async => null,
      keepAwake: ({required isOn}) async {},
      play: (_) async {},
      timers: timers.call,
      clock: timers.clock,
    );
    await tiny.turnOn();
  });
  tearDown(() async {
    await speech.close();
    await tiny.close();
    await sound.close();
    await server.close();
    await home.delete(recursive: true);
    expect(timers.running, 0);
  });

  Future<void> say(String words) async {
    line.hear(utf8.encode(words));
    await pumpEventQueue();
  }

  test('TinyASR hears the microphone, not the system', () async {
    system.obstacle = SpeechObstacle.unsupported;
    final listening = await speech.listen();
    expect(line.isOn, isTrue);
    expect(line.isCall, isFalse);
    expect(session.calls, contains('hearing'));
    await say('buenos ');
    expect(listening.text.value, 'buenos');
    await say('días');
    await listening.finish();
    expect(await listening.done, 'buenos días');
    expect(line.isOn, isFalse);
    expect(line.isHeard, isFalse);
    expect(ear.calls, ['open es.tzf', 'live es', 'finish']);
    expect(system.starts, 0);
  });

  test('dictation ends after the pause', () async {
    final listening = await speech.listen(
      endsAfterPause: const Duration(seconds: 3),
    );
    await say('hola');
    await timers.elapse(const Duration(seconds: 4));
    expect(await listening.done, 'hola');
    expect(line.isOn, isFalse);
  });

  test('a talk goes on in the next stretch after a silence', () async {
    final listening = await speech.listen();
    await say('uno');
    await timers.elapse(const Duration(seconds: 9));
    expect(line.isOn, isTrue);
    await say('dos');
    expect(listening.text.value, 'uno dos');
    expect(ear.calls.where((call) => call == 'live es'), hasLength(2));
    await listening.cancel();
    expect(line.isOn, isFalse);
    expect(ear.calls.last, 'drop');
  });

  test('without its model, the system listens', () async {
    await tiny.turnOff();
    final listening = await speech.listen();
    expect(system.calls, ['start es']);
    expect(line.starts, 0);
    await listening.cancel();
  });

  test('a model that does not load leaves it to the system', () async {
    ear.error = const NativeException.unsupported();
    final listening = await speech.listen();
    expect(system.calls, ['start es']);
    await listening.cancel();
    system.obstacle = SpeechObstacle.notAllowed;
    await expectLater(
      speech.listen(),
      throwsA(
        isA<SpeechUnavailable>().having(
          (e) => e.obstacle,
          'obstacle',
          SpeechObstacle.notAllowed,
        ),
      ),
    );
  });

  test('a microphone that is not allowed is reported', () async {
    line.error = const NativeException(NativeErrorCode.permission, '');
    await expectLater(
      speech.listen(),
      throwsA(
        isA<SpeechUnavailable>().having(
          (e) => e.obstacle,
          'obstacle',
          SpeechObstacle.notAllowed,
        ),
      ),
    );
    expect(ear.calls.last, 'drop');
  });

  test('a microphone that breaks keeps the words', () async {
    final listening = await speech.listen();
    await say('hola');
    line.breakDown();
    await pumpEventQueue();
    expect(await listening.done, 'hola');
    expect(listening.obstacle, SpeechObstacle.busy);
    expect(ear.calls.last, 'drop');
  });

  test('sound that comes late is not heard', () async {
    final listening = await speech.listen();
    await listening.cancel();
    line.isOn = true;
    line.hear(Uint8List(2));
    await pumpEventQueue();
    expect(await listening.done, isEmpty);
    line.isOn = false;
  });
}
