import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'speech_bench.dart';

/// A part of the system that never answers keeps the ear from nobody.
void main() {
  setUpSpeech();

  const long = Duration(seconds: 20);

  test('the user may take their time with what the system asks', () async {
    final starting = recognizer.starting = Completer<void>();
    note('listen', speech.listen().then((_) => 'on'));
    await timers.elapse(const Duration(minutes: 2));
    expect(events, isNot(anyElement(startsWith('listen'))));
    starting.complete();
    await pumpEventQueue();
    expect(events, contains('listen on'));
    expect(recognizer.isOn, isTrue);
  });

  test('a microphone that does not go off leaves the voice free', () async {
    await speech.listen();
    final cancelling = recognizer.cancelling = Completer<void>();
    note('close', speech.closeCall().then((_) => 'done'));
    await timers.elapse(long);
    await timers.elapse(long);
    expect(events, contains('close done'));
    note('say', speech.say('Hello.'));
    await pumpEventQueue();
    expect(voice.given, ['Hello.']);
    voice.sayOne();
    recognizer.cancelling = null;
    cancelling.complete();
    await timers.elapse(long);
  });

  test('a system that never says whether there is a call', () async {
    session.asking = Completer<void>();
    note('listen', speech.listen());
    await timers.elapse(long);
    expect(events, contains('listen SpeechUnavailable: busy'));
    note('close', speech.closeCall().then((_) => 'done'));
    await timers.elapse(long);
    expect(events, contains('close done'));
    session.asking!.complete();
    await pumpEventQueue();
    expect(recognizer.starts, 0, reason: 'nobody waits for it');
  });

  test('a microphone that breaks in an unexpected way', () async {
    recognizer.starting = Completer<void>()..future.ignore();
    recognizer.starting!.completeError(StateError('broken'));
    await expectLater(speech.listen(), throwsStateError);
    expect(speech.isHearing, isFalse);
    recognizer.starting = null;
    await (await speech.listen()).cancel();
  });
}
