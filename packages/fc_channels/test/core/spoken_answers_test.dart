import 'dart:convert';

import 'package:fc_channels/fc_channels.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'support/bench.dart';

final IncomingFile _voice = IncomingFile(
  name: 'voice.ogg',
  mimeType: 'audio/ogg',
  isVoiceNote: true,
  open: (_) => Stream.value(utf8.encode('OggS')),
);

Future<(Bench, FakeSpeechSynthesis)> _open({bool isOn = true}) async {
  final speech = FakeSpeechSynthesis();
  final bench = await Bench.open(
    host: FakeHost(speechSynthesis: speech),
    rules: {if (!isOn) 'voice_replies': false},
  );
  bench.phone.host.hears = 'What is the plan?';
  bench.phone.model.otherwise = ScriptedModel.saying('Bread first.');
  return (bench, speech);
}

void main() {
  test('a voice note is answered in writing and aloud', () async {
    final (bench, speech) = await _open();
    await bench.channel.receive('', files: [_voice]);
    await bench.sent(2);
    expect(speech.said, [(text: 'Bread first.', language: null)]);
    final [written, spoken] = bench.channel.sent;
    expect(written.text, 'Bread first.');
    expect(spoken.text, isEmpty);
    expect(spoken.media.single.mimeType, 'audio/mp4');
    expect(spoken.media.single.name, 'voice.m4a');
  });

  test('where only Opus is a voice message, it is asked for', () async {
    final (bench, speech) = await _open();
    speech.writesOpus = true;
    bench.channel.traits = const ChannelTraits(needsOpus: true);
    await bench.channel.receive('', files: [_voice]);
    await bench.sent(2);
    expect(bench.channel.sent.last.media.single.mimeType, 'audio/ogg');
    expect(bench.channel.sent.last.media.single.name, 'voice.ogg');

    // An older phone writes what it can, and that is played too.
    speech.writesOpus = false;
    await bench.channel.receive('', files: [_voice]);
    await bench.sent(4);
    expect(bench.channel.sent.last.media.single.mimeType, 'audio/mp4');
  });

  test('only a voice note, and not where it is turned off', () async {
    final (bench, speech) = await _open();
    await bench.channel.receive('What is the plan?');
    await bench.sent(1);
    expect(speech.said, isEmpty);

    final (other, silent) = await _open(isOn: false);
    await other.channel.receive('', files: [_voice]);
    await other.sent(1);
    await pumpEventQueue();
    expect(silent.said, isEmpty);
    expect(other.texts, ['Bread first.']);
  });

  test('without a voice the written answer is all', () async {
    final (bench, speech) = await _open();
    speech.isMute = true;
    await bench.channel.receive('', files: [_voice]);
    await bench.until(() => speech.said.isNotEmpty);
    await pumpEventQueue();
    expect(bench.texts, ['Bread first.']);
  });

  test('a long answer is only written', () async {
    final (bench, speech) = await _open();
    final long = 'word ' * 700;
    bench.phone.model.otherwise = ScriptedModel.saying(long);
    await bench.channel.receive('', files: [_voice]);
    await bench.until(() => bench.channel.sent.isNotEmpty);
    await pumpEventQueue();
    expect(speech.said, isEmpty);
    expect(bench.channel.sent.every((m) => m.media.isEmpty), isTrue);
  });
}
