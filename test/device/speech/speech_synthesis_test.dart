import 'dart:convert';

import 'package:fc_native/fc_native.dart';
import 'package:fc_native/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/speech/speech_synthesis.dart';
import 'package:flutterclaw/device/speech/voice_engine.dart';

void main() {
  late FakeSpeechFile native;
  late PhoneSpeechSynthesis speech;

  setUp(() {
    native = FakeSpeechFile();
    speech = PhoneSpeechSynthesis(
      native,
      choice: () =>
          const VoiceChoice(language: 'de-DE', voiceId: 'de-voice', speed: 1.5),
    );
  });

  test('says what a voice can read, with the voice of the user', () async {
    final sound = await speech.synthesize(
      '**Hallo** du.\n\n```\ncode\n```\n\n- Bis [bald](https://example.org).',
    );
    expect(utf8.decode(sound!), 'Hallo du.\nBis bald.');
    expect(native.written.single, (
      text: 'Hallo du.\nBis bald.',
      voiceId: 'de-voice',
      language: 'de-DE',
      speed: 1.5,
    ));
  });

  test('another language is read by the voice of the system', () async {
    await speech.synthesize('Good morning', language: 'en-US');
    expect(native.written.single.voiceId, isNull);
    expect(native.written.single.language, 'en-US');
  });

  test(
    'Opus where the phone writes it, and the usual file otherwise',
    () async {
      final opus = [...ascii.encode('OggS'), 1, 2];
      native.opusFile = opus;
      expect(await speech.synthesize('Hallo', prefersOpus: true), opus);
      expect(native.written, isEmpty, reason: 'said once');

      // An encoder of some maker that writes something else.
      native.opusFile = [];
      final usual = await speech.synthesize('Hallo', prefersOpus: true);
      expect(utf8.decode(usual!), 'Hallo');

      native.opusFile = null;
      final older = await speech.synthesize('Hallo', prefersOpus: true);
      expect(utf8.decode(older!), 'Hallo');
    },
  );

  test('nothing to say, and a phone that cannot', () async {
    expect(await speech.synthesize('```\nonly code\n```'), isNull);
    expect(native.written, isEmpty);
    native.problem = const NativeException.unsupported('No voice');
    expect(await speech.synthesize('Hello'), isNull);
  });
}
