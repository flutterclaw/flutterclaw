import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/speech.dart';
import 'package:flutterclaw/device/speech/recognizer.dart';
import 'package:flutterclaw/device/speech/sound.dart';
import 'package:flutterclaw/device/speech/voice_box.dart';
import 'package:flutterclaw/device/speech/voice_engine.dart';

import 'speech_bench.dart';

void main() {
  setUpSpeech();

  test('the languages are those the phone recognizes', () async {
    recognized = const ['ca-ES', 'de-DE'];
    expect(await speech.languages(), ['ca-ES', 'de-DE']);
  });

  test('the voices have to do when the phone does not say', () async {
    expect(await speech.languages(), {
      for (final voice in await speech.voices()) voice.language,
    });
  });

  test('it says whether it writes down recordings by itself', () async {
    expect(await speech.writesDown(), isNull);
    offline = const ['de-DE'];
    expect(await speech.writesDown(), isFalse);
    choice = const VoiceChoice(language: 'de-AT');
    expect(await speech.writesDown(), isTrue);
    offline = const [];
    expect(await speech.writesDown(), isFalse);
  });

  group('The tones of a talk', () {
    test('before the microphone is on, and after it is off', () async {
      speech.isInTalk = true;
      final listening = await speech.listen(opensCall: true);
      expect(events, ['awake true', 'tone begun']);
      unawaited(listening.cancel());
      unawaited(speech.closeCall());
      speech.isInTalk = false;
      await timers.elapse(const Duration(seconds: 1));
      expect(events.last, 'tone ended');
      expect(session.calls.last, 'back');
      expect(session.calls.where((call) => call == 'back'), hasLength(1));
    });

    test('not when media are silent or the user is on the phone', () async {
      session.isQuiet = true;
      await (await speech.listen(opensCall: true)).cancel();
      session
        ..isQuiet = false
        ..hasCall = true;
      await speech.closeCall();
      expect(events, isEmpty);
    });

    test('not without a microphone', () async {
      recognizer.obstacle = SpeechObstacle.notAllowed;
      await expectLater(
        speech.listen(opensCall: true),
        unavailable(SpeechObstacle.notAllowed),
      );
      expect(events, isEmpty);
    });
  });

  group('Reading aloud', () {
    test('one after the other, without a gap and one part ahead', () async {
      note('a', speech.say('One.'));
      note('b', speech.speak('**Two**.'));
      note('c', speech.say('Three.'));
      await pumpEventQueue();
      expect(voice.given, ['One.', 'Two.']);
      expect(speech.isSpeaking.value, isTrue);
      voice.sayOne();
      await pumpEventQueue();
      expect(events, ['a null']);
      expect(voice.given.last, 'Three.');
      voice
        ..sayOne()
        ..sayOne();
      await pumpEventQueue();
      expect(events, ['a null', 'b ${SpokenEnd.finished}', 'c null']);
      expect(speech.isSpeaking.value, isFalse);
    });

    test('takes the sound once and gives it back later', () async {
      note('a', speech.say('One.'));
      await pumpEventQueue();
      voice.sayOne();
      await timers.elapse(const Duration(milliseconds: 100));
      note('b', speech.say('Two.'));
      await pumpEventQueue();
      expect(session.calls, isNot(contains('back')));
      voice.sayOne();
      await timers.elapse(const Duration(seconds: 1));
      expect(session.calls.last, 'back');
    });

    test('nothing for what has no words', () async {
      await speech.say('---\n```\ncode\n```\n🎉');
      expect(voice.given, isEmpty);
      expect(session.calls, isEmpty);
    });

    test('stops at once, and late news change nothing', () async {
      note('a', speech.say('One.'));
      note('b', speech.say('Two.'));
      await pumpEventQueue();
      voice.listener!.onStart();
      await speech.hush();
      await pumpEventQueue();
      expect(events, ['a null', 'b null']);
      expect(voice.stops, 1);
      note('c', speech.say('Three.'));
      await pumpEventQueue();
      // The end of the first one, which came to late to be stopped.
      voice.listener!.onEnd();
      await pumpEventQueue();
      expect(speech.isSpeaking.value, isTrue);
      voice.sayOne();
      await pumpEventQueue();
      expect(events.last, 'c null');
    });

    test('one can be called off, and the others are read', () async {
      final cancel = CancelToken();
      note('a', speech.speak('One.', cancel: cancel));
      note('b', speech.say('Two.'));
      await pumpEventQueue();
      voice.listener!.onStart();
      cancel.cancel();
      await pumpEventQueue();
      expect(events, ['a ${SpokenEnd.stopped}']);
      expect(voice.given, ['One.', 'Two.', 'Two.']);
      voice.sayOne();
      await pumpEventQueue();
      expect(events.last, 'b null');
    });

    test('a voice that fails or hangs is given up', () async {
      note('a', speech.say('One.'));
      note('b', speech.say('Two.'));
      await pumpEventQueue();
      voice.listener!.onFail(SpeechObstacle.offline);
      await pumpEventQueue();
      expect(events, ['a SpeechUnavailable: offline']);
      await timers.elapse(const Duration(seconds: 16));
      expect(events.last, 'b SpeechUnavailable: unsupported');
      expect(speech.isSpeaking.value, isFalse);
      voice.error = const SpeechUnavailable(SpeechObstacle.unsupported);
      await expectLater(
        speech.say('Three.'),
        unavailable(SpeechObstacle.unsupported),
      );
    });

    test('not during a call', () async {
      session.allows = false;
      await expectLater(speech.say('One.'), unavailable(SpeechObstacle.busy));
      session.allows = true;
      note('b', speech.say('Two.'));
      await pumpEventQueue();
      expect(voice.given, ['Two.']);
      voice.sayOne();
      await pumpEventQueue();
    });

    test('in another language, with the voice that fits', () async {
      voice.all = const [
        Voice(id: 'a', name: 'Ann', language: 'en-US'),
        Voice(id: 'b', name: 'Bea', language: 'es-ES'),
      ];
      choice = const VoiceChoice(language: 'en-US', voiceId: 'b', speed: 1.5);
      note('a', speech.speak('Hola', language: 'es-AR'));
      note('b', speech.speak('Hallo', language: 'de'));
      note('c', speech.speak('Hello'));
      await pumpEventQueue();
      voice.sayOne();
      await pumpEventQueue();
      voice
        ..sayOne()
        ..sayOne();
      await pumpEventQueue();
      expect(
        [for (final c in voice.choices) (c.language, c.voiceId, c.speed)]
          ..sort((a, b) => a.$1.compareTo(b.$1)),
        [('de', null, 1.5), ('en-US', 'b', 1.5), ('es-AR', 'b', 1.5)],
      );
    });
  });

  group('Never both', () {
    test('the microphone silences the voice, and the voice waits', () async {
      note('a', speech.say('One.'));
      await pumpEventQueue();
      final listening = await speech.listen();
      expect(events, ['a null']);
      note('b', speech.say('Two.'));
      await pumpEventQueue();
      expect(voice.given, ['One.']);
      expect(sound.isTalking.value, isTrue);
      await listening.cancel();
      await pumpEventQueue();
      expect(voice.given.last, 'Two.');
      expect(recognizer.isOn, isFalse);
      voice.sayOne();
      await pumpEventQueue();
    });

    test('a second one ends the first and keeps its words', () async {
      final first = await speech.listen();
      recognizer.listener!.onWords('Dear', isFinal: false);
      note('first', first.done);
      final second = speech.listen();
      await pumpEventQueue();
      recognizer.listener!.onWords('Dear Ann', isFinal: true);
      final listening = await second;
      expect(speech.isHearing, isTrue);
      note('voice', speech.say('Not now.'));
      await pumpEventQueue();
      expect(voice.given, isEmpty);
      await listening.cancel();
      await pumpEventQueue();
      expect(voice.given, ['Not now.']);
      expect(events, ['first Dear Ann']);
    });
  });

  group('Something else takes the sound', () {
    test('the break comes first', () async {
      note('a', speech.say('One.'));
      await pumpEventQueue();
      session.controller.add(SoundEvent.headphonesGone);
      await pumpEventQueue();
      expect(events, ['headphonesGone', 'a null']);
      final listening = await speech.listen();
      recognizer.listener!.onWords('Half a', isFinal: false);
      note('done', listening.done);
      session.controller.add(SoundEvent.lost);
      await pumpEventQueue();
      expect(events.skip(2), ['interrupted', 'done Half a']);
    });

    test('the recognizer itself is no break, a call is', () async {
      final listening = await speech.listen();
      note('done', listening.done);
      session.controller.add(SoundEvent.lostBriefly);
      await pumpEventQueue();
      expect(events, isEmpty);
      session.hasCall = true;
      recognizer.listener!.onEnd(StretchFault.busy);
      await pumpEventQueue();
      expect(events, ['interrupted', 'done ']);
      session.hasCall = false;
    });

    test('is nothing to tell while the app is silent', () async {
      final listening = await speech.listen();
      await listening.cancel();
      await pumpEventQueue();
      session.controller.add(SoundEvent.lost);
      expect(events, isEmpty);
    });
  });

  test('a talk keeps the sound and the screen', () async {
    speech.isInTalk = true;
    await pumpEventQueue();
    note('a', speech.say('One.'));
    await pumpEventQueue();
    voice.sayOne();
    await timers.elapse(const Duration(seconds: 1));
    final listening = await speech.listen();
    await listening.cancel();
    await pumpEventQueue();
    expect(session.calls.toSet(), {'talk'});
    speech.isInTalk = false;
    await pumpEventQueue();
    expect(session.calls.last, 'back');
    expect(events, ['awake true', 'a null', 'awake false']);
  });
}
