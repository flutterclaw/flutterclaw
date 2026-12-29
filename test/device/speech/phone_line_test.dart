import 'dart:async';
import 'dart:typed_data';

import 'package:audio_session/audio_session.dart';
import 'package:fc_native/fc_native.dart';
import 'package:fc_native/testing.dart' show FakeLine;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/speech.dart';
import 'package:flutterclaw/device/speech/call_tones.dart';
import 'package:flutterclaw/device/speech/phone_line.dart';
import 'package:flutterclaw/device/speech/sound.dart';
import 'package:flutterclaw/device/speech/sound_level.dart';
import 'package:flutterclaw/device/speech/sound_session.dart';

import '../manual_timers.dart';
import 'speech_bench.dart';

/// So many milliseconds of a square wave, 24000 samples per second.
Uint8List _tone(int milliseconds, {int height = 8000}) =>
    Int16List.fromList(List.filled(24 * milliseconds, height)).buffer
        .asUint8List();

void main() {
  setUpSpeech();
  late FakeLine native;
  late PhoneLine phone;
  final awake = <bool>[];

  setUp(() {
    native = FakeLine();
    awake.clear();
    phone = PhoneLine(
      native: native,
      sound: sound,
      silence: speech.silence,
      keepAwake: ({required isOn}) async => awake.add(isOn),
      clock: timers.clock,
      timers: timers.call,
      repeat: timers.periodic,
    );
    addTearDown(phone.close);
  });

  test('takes the sound, and gives everything back', () async {
    expect(sound.isInTalk.value, isFalse);
    final line = await phone.open();
    expect(session.calls, ['call']);
    expect((native.isOn, sound.isInTalk.value), (true, true));
    expect(awake, [true]);
    expect(await sound.isInCall(), isTrue);
    final heard = <int>[];
    line.heard.listen(heard.addAll);
    native.hear(Uint8List.fromList([1, 2]));
    line.isMuted = true;
    await pumpEventQueue();
    expect(native.isMuted, isTrue);
    expect(heard, [1, 2]);

    await line.close();
    await line.close();
    expect((native.isOn, sound.isInTalk.value), (false, false));
    expect(awake, [true, false]);
    expect(session.calls, ['call', 'back']);
    expect(await sound.isInCall(), isFalse);
  });

  test('knows how long the agent is heard', () async {
    final line = await phone.open();
    line.play(_tone(60));
    expect(line.isPlaying.value, isTrue);
    expect(native.played.length, 24 * 60 * 2);
    native.quiet();
    expect(line.isPlaying.value, isFalse);
    line
      ..play(_tone(60))
      ..hush();
    expect(line.isPlaying.value, isFalse);
    expect(native.hushes, 1);
  });

  test('a tone is heard, and does not reach the agent', () async {
    final line = await phone.open();
    final heard = <int>[];
    line.heard.listen(heard.addAll);
    line.ring(CallTone.begun);
    await pumpEventQueue();
    expect(native.played.length, samplesOf(CallTone.begun).length);
    expect(line.isPlaying.value, isFalse, reason: 'the agent says nothing');
    native.hear(Uint8List.fromList([1, 2]));
    await timers.elapse(const Duration(seconds: 1));
    native.hear(Uint8List.fromList([3, 4]));
    expect(heard, [3, 4]);
  });

  test('the last tone is heard before the call goes', () async {
    final line = await phone.open();
    line.ring(CallTone.ended);
    unawaited(line.close());
    unawaited(speech.say('It broke.'));
    await pumpEventQueue();
    expect(native.isOn, isTrue);
    expect(voice.given, isEmpty);
    // Whoever wants the next call has to wait for it.
    final next = phone.open();
    await timers.elapse(const Duration(seconds: 1));
    await next;
    expect((native.starts, native.isOn), (2, true));
  });

  test('no tone when media are silent, or when the sound is gone', () async {
    session.isQuiet = true;
    var line = await phone.open();
    line.ring(CallTone.begun);
    await pumpEventQueue();
    expect(native.played.length, 0);
    await line.close();
    session.isQuiet = false;
    line = await phone.open();
    session.controller.add(SoundEvent.lost);
    line.ring(CallTone.ended);
    await pumpEventQueue();
    expect((native.played.length, native.isOn), (0, false));
  });

  test('is no talk before the user has allowed the microphone', () async {
    native.error = const NativeException(NativeErrorCode.permission, 'no');
    final talks = <bool>[];
    sound.isInTalk.changes.listen(talks.add);
    await expectLater(phone.open(), unavailable(SpeechObstacle.notAllowed));
    expect(talks, isEmpty, reason: 'the service would fail without it');
    expect(session.calls, ['call', 'back']);
  });

  test('is not there during a telephone call', () async {
    session.hasCall = true;
    await expectLater(phone.open(), unavailable(SpeechObstacle.busy));
    session
      ..hasCall = false
      ..allows = false;
    await expectLater(phone.open(), unavailable(SpeechObstacle.busy));
    expect(native.starts, 0);
  });

  for (final (event, reason) in [
    (SoundEvent.lost, SpeechBreak.interrupted),
    (SoundEvent.lostBriefly, SpeechBreak.interrupted),
    (SoundEvent.headphonesGone, SpeechBreak.headphonesGone),
  ]) {
    test('ends by itself: ${event.name}', () async {
      final line = await phone.open();
      session.controller.add(event);
      expect(await line.broken, reason);
      await pumpEventQueue();
      expect(native.isOn, isFalse);
      expect(sound.isInTalk.value, isFalse);
    });
  }

  test('ends by itself: the system fails', () async {
    final line = await phone.open();
    native.breakDown();
    expect(await line.broken, SpeechBreak.interrupted);
  });

  test('there is one at a time', () async {
    final first = await phone.open();
    final second = await phone.open();
    first.play(_tone(1));
    expect(native.played.length, 0);
    second.play(_tone(1));
    expect(native.played.length, 48);
  });

  test(
    'what is read aloud meanwhile does not set up the sound again',
    () async {
      await phone.open();
      unawaited(speech.say('I need your answer.'));
      await timers.elapse(const Duration(seconds: 1));
      expect(session.calls, ['call']);
      await speech.hush();
      await timers.elapse(const Duration(seconds: 1));
      expect(session.calls, ['call']);
    },
  );

  test('nothing else listens meanwhile', () async {
    await phone.open();
    await expectLater(speech.listen(), unavailable(SpeechObstacle.busy));
    expect(native.isOn, isTrue);
  });

  test('both platforms take out the echo', () {
    final setup = configurationFor(SoundUse.call);
    expect(setup.avAudioSessionMode, AVAudioSessionMode.voiceChat);
    expect(setup.avAudioSessionCategory, AVAudioSessionCategory.playAndRecord);
    expect(
      setup.androidAudioAttributes!.usage,
      AndroidAudioUsage.voiceCommunication,
    );
  });

  group('loudness', () {
    test('of silence, and of a voice', () {
      expect(loudnessOf(Uint8List(0)), 0);
      expect(loudnessOf(_tone(10, height: 0)), 0);
      expect(loudnessOf(_tone(10, height: 1000)), inExclusiveRange(0.3, 0.8));
      expect(loudnessOf(_tone(10, height: 30000)), 1);
    });

    test('follows what is played, only while somebody looks', () async {
      final timers = ManualTimers();
      final level = PlayedLevel(
        samplesPerSecond: 24000,
        clock: timers.clock,
        repeat: timers.periodic,
      );
      level
        ..add(_tone(120, height: 30000))
        ..add(_tone(120, height: 0));
      expect(timers.running, 0);
      final seen = <double>[];
      void look() => seen.add(level.value);
      level.addListener(look);
      expect(timers.running, 1);
      await timers.elapse(const Duration(milliseconds: 300));
      expect(seen, [1, 0]);
      expect(timers.running, 0);
      level.add(_tone(600));
      level.clear();
      expect((timers.running, level.value), (0, 0));
      level.dispose();
    });
  });
}
