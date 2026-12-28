import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/speech/recognizer.dart';
import 'package:flutterclaw/device/speech/spoken_text.dart';
import 'package:flutterclaw/device/speech/voice_engine.dart';
import 'package:flutterclaw/device/speech/voice_pulse.dart';

import '../manual_timers.dart';

final class _Stretch implements StretchListener {
  final List<Object?> calls = [];

  @override
  void onWords(String words, {required bool isFinal}) =>
      calls.add((words, isFinal));
  @override
  void onLevel(double level) => calls.add(level);
  @override
  void onEnd(StretchFault? fault) => calls.add(fault);
}

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

  Future<void> tell(String channel, String method, [Object? arguments]) =>
      messenger.handlePlatformMessage(
        channel,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall(method, arguments),
        ),
        (_) {},
      );

  group('Text for the ear', () {
    test('leaves out what is for the eye', () {
      expect(
        spokenParts('''
# A **title**
- [x] _one_ [link](https://a.example/x_y) and `code`
> see https://www.example.com/a/long?path=1

| a | b |
|---|---|
| 1 | 2 |
~~~dart
main() {}
~~~
snake_case 5 * 3 🎉
***
'''),
        [
          'A title',
          'one link and code',
          'see example.com',
          ', a , b ,',
          ', 1 , 2 ,',
          'snake_case 5 3',
        ],
      );
    });

    test('splits at sentences, else at words, never inside a letter', () {
      expect(spokenParts('One two. Three four. Five', longest: 21), [
        'One two. Three four.',
        'Five',
      ]);
      expect(spokenParts('aaaa bbbb cccc', longest: 10), ['aaaa bbbb', 'cccc']);
      expect(spokenParts('𝒳𝒳𝒳', longest: 3), ['𝒳', '𝒳', '𝒳']);
    });

    test('is quick with hostile text', () {
      final watch = Stopwatch()..start();
      for (final text in ['-|', '[', '<a', '![](', '*_', 'http://', '> ']) {
        spokenParts(text * 20000);
      }
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    });
  });

  test('the closest language', () {
    const offered = ['en-US', 'es-ES', 'es_MX', 'zh-CN', 'zh-TW', 'fil-PH'];
    expect(closestLanguage('es-MX', offered), 'es_MX');
    expect(closestLanguage('es-AR', offered), startsWith('es'));
    expect(closestLanguage('zh-Hant-TW', offered), 'zh-TW');
    expect(closestLanguage('cmn-Hans-CN', offered), startsWith('zh'));
    expect(closestLanguage('de', offered), isNull);
    expect(closestLanguage('fi', offered), isNull);
  });

  test('the estimate of the voice', () async {
    final timers = ManualTimers();
    final pulse = VoicePulse(clock: timers.clock, repeat: timers.periodic)
      ..start();
    expect(timers.running, 0);
    void listener() {}
    pulse
      ..addListener(listener)
      ..word(6);
    final first = pulse.value;
    await timers.elapse(const Duration(milliseconds: 300));
    expect(pulse.value, lessThan(first / 2));
    await timers.elapse(const Duration(seconds: 1));
    expect(pulse.value, inInclusiveRange(0.2, 0.6));
    pulse.removeListener(listener);
    expect(timers.running, 0);
    pulse.stop();
    expect(pulse.value, 0);
    pulse.dispose();
  });

  test('the recognition of the system', () async {
    const name = 'plugin.csdcorp.com/speech_to_text';
    final calls = <MethodCall>[];
    var starts = true;
    messenger.setMockMethodCallHandler(const MethodChannel(name), (call) async {
      calls.add(call);
      if (call.method == 'listen') {
        if (starts) await tell(name, 'notifyStatus', 'listening');
        return starts;
      }
      return true;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(const MethodChannel(name), null),
    );
    final recognizer = SystemRecognizer(isAndroid: true);
    expect(await recognizer.prepare(), isNull);
    expect(calls.single.arguments, containsPair('noBluetooth', true));

    final heard = _Stretch();
    expect(await recognizer.start(heard, language: 'es-AR'), isTrue);
    expect(calls.last.arguments, containsPair('localeId', 'es-AR'));
    expect(calls.last.arguments, containsPair('partialResults', true));
    await tell(name, 'soundLevelChange', 4.0);
    await tell(
      name,
      'textRecognition',
      '{"alternates":[{"recognizedWords":"Hola","confidence":1.0}],'
          '"resultType":2}',
    );
    await tell(name, 'notifyStatus', 'done');
    expect(heard.calls, [0.5, ('Hola', true), null]);

    final second = _Stretch();
    starts = false;
    expect(await recognizer.start(second, language: 'es'), isFalse);
    expect(second.calls, [StretchFault.busy]);

    final third = _Stretch();
    starts = true;
    await recognizer.start(third, language: 'es');
    await tell(
      name,
      'notifyError',
      '{"errorMsg":"error_network","permanent":true}',
    );
    await tell(name, 'notifyStatus', 'doneNoResult');
    expect(third.calls, [StretchFault.offline]);
    await recognizer.cancel();
    expect(faultOf('error_no_match'), isNull);
    expect(faultOf('error_unknown (-1009)'), StretchFault.offline);
  });
}
