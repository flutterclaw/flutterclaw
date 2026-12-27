import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/speech.dart';
import 'package:flutterclaw/device/speech/phone_speech.dart';
import 'package:flutterclaw/device/speech/sound.dart';
import 'package:flutterclaw/device/speech/voice_engine.dart';

import '../manual_timers.dart';
import 'fakes.dart';

Matcher unavailable(SpeechObstacle obstacle) => throwsA(
  isA<SpeechUnavailable>().having((e) => e.obstacle, 'obstacle', obstacle),
);

late ManualTimers timers;
late FakeVoice voice;
late FakeRecognizer recognizer;
late FakeSession session;
late SoundDesk sound;
late PhoneSpeech speech;
late List<String> events;
var choice = const VoiceChoice(language: 'en-US');

/// A new [speech] with its fakes for every test of a file.
void setUpSpeech() {
  setUp(() {
    timers = ManualTimers();
    voice = FakeVoice();
    recognizer = FakeRecognizer();
    session = FakeSession();
    sound = SoundDesk(() async => session);
    events = [];
    choice = const VoiceChoice(language: 'en-US');
    speech = PhoneSpeech(
      voice: voice,
      recognizer: recognizer,
      sound: sound,
      choice: () => choice,
      keepAwake: ({required isOn}) async => events.add('awake $isOn'),
      timers: timers.call,
      clock: timers.clock,
    );
    speech.breaks.listen((reason) => events.add(reason.name));
  });
  tearDown(() async {
    unawaited(speech.close());
    await pumpEventQueue();
    expect(timers.running, 0);
  });
}

/// Writes how [work] ends into [events].
void note(String name, Future<Object?> work) => unawaited(
  work.then(
    (value) => events.add('$name $value'),
    onError: (Object error) => events.add('$name $error'),
  ),
);
