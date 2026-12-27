import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/speech.dart';
import 'package:flutterclaw/device/speech/recognizer.dart';

import 'speech_bench.dart';

void main() {
  setUpSpeech();

  group('Listening', () {
    test('ends after a pause, but not before the first word', () async {
      final listening = await speech.listen(
        endsAfterPause: const Duration(seconds: 1),
      );
      note('done', listening.done);
      await timers.elapse(const Duration(seconds: 20));
      expect(events, isEmpty);
      recognizer.listener!.onWords('Hello', isFinal: false);
      await timers.elapse(const Duration(milliseconds: 800));
      recognizer.listener!.onWords('Hello there', isFinal: false);
      await timers.elapse(const Duration(milliseconds: 800));
      expect(recognizer.calls, ['start en-US']);
      await timers.elapse(const Duration(milliseconds: 300));
      expect(recognizer.calls.last, 'stop');
      recognizer.listener!.onWords('Hello there!', isFinal: true);
      await pumpEventQueue();
      expect(events, ['done Hello there!']);
      expect(recognizer.isOn, isFalse);
      expect(session.calls, isEmpty);
    });

    test('takes what there is when the last words do not come', () async {
      final listening = await speech.listen();
      recognizer.listener!.onWords('Hello', isFinal: false);
      note('done', listening.done);
      unawaited(listening.finish());
      await timers.elapse(const Duration(seconds: 3));
      expect(events, ['done Hello']);
    });

    test('waits for words that come after the end', () async {
      final listening = await speech.listen();
      note('done', listening.done);
      unawaited(listening.finish());
      recognizer.listener!
        ..onEnd(null)
        ..onWords('Hello', isFinal: true);
      await pumpEventQueue();
      expect(events, ['done Hello']);
    });

    test('a dictation goes on when the system ends a stretch', () async {
      final listening = await speech.listen();
      final texts = <String>[];
      listening.text.changes.listen(texts.add);
      await timers.elapse(const Duration(seconds: 1));
      recognizer.listener!.onWords('One', isFinal: true);
      await pumpEventQueue();
      await timers.elapse(const Duration(seconds: 1));
      recognizer.listener!.onEnd(null);
      await timers.elapse(const Duration(seconds: 1));
      recognizer.listener!.onWords('two', isFinal: false);
      expect(recognizer.starts, 3);
      unawaited(listening.finish());
      recognizer.listener!.onWords('two', isFinal: true);
      expect(await listening.done, 'One two');
      expect(texts, ['One', 'One two']);
    });

    test('nobody is there', () async {
      final listening = await speech.listen();
      note('done', listening.done);
      for (var i = 0; i < 12; i++) {
        await timers.elapse(const Duration(seconds: 5));
        recognizer.listener!.onEnd(null);
      }
      await pumpEventQueue();
      expect(events, ['done ']);
      expect(recognizer.starts, 12);
    });

    test('what is in the way', () async {
      recognizer.obstacle = SpeechObstacle.notAllowed;
      await expectLater(
        speech.listen(),
        unavailable(SpeechObstacle.notAllowed),
      );
      recognizer
        ..obstacle = null
        ..begins = false
        ..fault = StretchFault.unsupported;
      await expectLater(
        speech.listen(),
        unavailable(SpeechObstacle.unsupported),
      );
      recognizer.begins = true;
      session.hasCall = true;
      await expectLater(speech.listen(), unavailable(SpeechObstacle.busy));
      session.hasCall = false;
      final listening = await speech.listen();
      await listening.cancel();
    });

    test('tries again when it was too soon', () async {
      final listening = await speech.listen(
        endsAfterPause: const Duration(seconds: 1),
      );
      recognizer.listener!.onEnd(StretchFault.tooSoon);
      await timers.elapse(const Duration(seconds: 1));
      expect(recognizer.starts, 2);
      recognizer.listener!.onWords('Yes', isFinal: true);
      expect(await listening.done, 'Yes');
    });

    test('a missing network is told with the end', () async {
      final listening = await speech.listen(
        endsAfterPause: const Duration(seconds: 1),
      );
      await timers.elapse(const Duration(seconds: 1));
      recognizer.listener!.onEnd(StretchFault.offline);
      expect(await listening.done, '');
      expect(listening.obstacle, SpeechObstacle.offline);
      await pumpEventQueue();
      // It may be back at once.
      await (await speech.listen()).cancel();
    });

    test('is over when it is called off while it begins', () async {
      recognizer.starting = Completer();
      note('listen', speech.listen().then((l) => l.done));
      await pumpEventQueue();
      unawaited(speech.close());
      await pumpEventQueue();
      recognizer.starting!.complete();
      await pumpEventQueue();
      expect(recognizer.isOn, isFalse);
      expect(events, ['listen ']);
    });

    test('tells how loud it is, ten times per second at most', () async {
      final listening = await speech.listen();
      final levels = <double>[];
      listening.level.addListener(() => levels.add(listening.level.value));
      for (final level in [0.1, 0.9, 0.2]) {
        timers.clock.advance(const Duration(milliseconds: 60));
        recognizer.listener!.onLevel(level);
      }
      expect(levels, [0.9]);
      await listening.cancel();
      expect(listening.level.value, 0);
    });
  });
}
