import 'package:fc_native/fc_native.dart';
import 'package:fc_native/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/speech.dart';
import 'package:flutterclaw/device/speech/system_voice.dart';
import 'package:flutterclaw/device/speech/voice_engine.dart';

final class _Heard implements VoiceListener {
  final List<String> calls = [];

  @override
  void onStart() => calls.add('start');
  @override
  void onWord(int length) => calls.add('word $length');
  @override
  void onEnd() => calls.add('end');
  @override
  void onFail(SpeechObstacle obstacle) => calls.add('fail ${obstacle.name}');
}

NativeVoice _voice(String id, String language, {String? name}) => NativeVoice(
  id: id,
  name: name,
  language: language,
  quality: NativeVoiceQuality.normal,
  needsNetwork: false,
);

void main() {
  late FakeSpeaker phone;
  late _Heard heard;
  late SystemVoice voice;

  setUp(() {
    phone = FakeSpeaker()
      ..all = [
        _voice('es-b', 'es-ES'),
        _voice('es-a', 'es-ES'),
        _voice('es-c', 'es-MX'),
        _voice('ann', 'en-US', name: 'Ann'),
      ];
    heard = _Heard();
    voice = SystemVoice(phone, nameOf: (number) => 'Voice $number')
      ..listener = heard;
  });

  const spanish = VoiceChoice(language: 'es-AR', voiceId: 'es-b', speed: 2);
  final unsupported = throwsA(
    isA<SpeechUnavailable>().having(
      (error) => error.obstacle,
      'obstacle',
      SpeechObstacle.unsupported,
    ),
  );

  test('voices without a name get a number, and keep their order', () async {
    expect(
      [for (final v in await voice.voices()) (v.id, v.name, v.language)],
      [
        ('es-b', 'Voice 1', 'es-ES'),
        ('es-a', 'Voice 2', 'es-ES'),
        ('es-c', 'Voice 1', 'es-MX'),
        ('ann', 'Ann', 'en-US'),
      ],
    );
  });

  test('a language that the phone has', () async {
    await voice.add('Hola', spanish);
    final given = phone.given.single;
    expect((given.text, given.voiceId, given.speed), ('Hola', 'es-b', 2.0));
    expect(given.language, startsWith('es-'));
    await expectLater(
      voice.add('Hallo', const VoiceChoice(language: 'de-DE')),
      unsupported,
    );
    expect(phone.given, hasLength(1));
  });

  test('a voice that is installed later is found', () async {
    const german = VoiceChoice(language: 'de-DE');
    await expectLater(voice.add('Hallo', german), unsupported);
    phone.all.add(_voice('de', 'de-DE'));
    await voice.voices();
    await voice.add('Hallo', german);
    expect(phone.given.single.language, 'de-DE');
  });

  test('another engine that has other languages', () async {
    await voice.add('Hola', spanish);
    phone.sayOne();
    phone.all = [_voice('es', 'es')];
    await expectLater(voice.add('Hola', spanish), unsupported);
    await voice.add('Hola', spanish);
    expect(phone.given.single.language, 'es');
  });

  test('nothing is heard while nothing is read', () async {
    await voice.voices();
    expect(phone.isHeard, isFalse);
    await voice.add('Uno', spanish);
    await voice.add('Dos', spanish);
    phone.sayOne();
    expect(phone.isHeard, isTrue);
    phone.sayOne();
    await pumpEventQueue();
    expect(phone.isHeard, isFalse);
    expect(heard.calls, ['start', 'end', 'start', 'end']);
  });

  test('words are told by their length', () async {
    await voice.add('Hola tú', spanish);
    final id = phone.given.single.id;
    phone
      ..tell(VoiceStarted(id: id))
      ..tell(VoiceReached(id: id, from: 5, to: 7));
    expect(heard.calls, ['start', 'word 2']);
  });

  test('a sentence without a sound starts and ends', () async {
    await voice.add('…', spanish);
    phone.tell(VoiceEnded(id: phone.given.single.id));
    expect(heard.calls, ['start', 'end']);
  });

  test('a failure waits for the sentences before it', () async {
    await voice.add('Uno', spanish);
    await voice.add('Dos', spanish);
    final [one, two] = [for (final sentence in phone.given) sentence.id];
    phone
      ..tell(VoiceStarted(id: one))
      ..tell(VoiceFailed(id: two, fault: VoiceFault.offline));
    expect(heard.calls, ['start']);
    phone.tell(VoiceEnded(id: one));
    expect(heard.calls, ['start', 'end', 'fail offline']);
    await pumpEventQueue();
    expect(phone.isHeard, isFalse);
  });

  test('late news about what was stopped change nothing', () async {
    await voice.add('Uno', spanish);
    final old = phone.given.single.id;
    await voice.stop();
    await voice.add('Dos', spanish);
    phone
      ..tell(VoiceStarted(id: old))
      ..tell(VoiceFailed(id: old, fault: VoiceFault.failed));
    expect(heard.calls, isEmpty);
    phone.sayOne();
    expect(heard.calls, ['start', 'end']);
  });

  test('says nothing that was stopped before it began', () async {
    final adding = voice.add('Uno', spanish);
    await voice.stop();
    await adding;
    expect(phone.given, isEmpty);
    expect(phone.isHeard, isFalse);
  });

  test('a phone without a voice', () async {
    phone.all = [];
    await expectLater(voice.voices(), unsupported);
    await expectLater(voice.add('Hola', spanish), unsupported);
    final missing = SystemVoice(Native.platform().voice, nameOf: (n) => '$n');
    TestWidgetsFlutterBinding.ensureInitialized();
    await expectLater(missing.voices(), unsupported);
    await missing.stop();
  });
}
