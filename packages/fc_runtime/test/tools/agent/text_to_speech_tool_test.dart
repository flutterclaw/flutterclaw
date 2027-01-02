import 'dart:io';

import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

void main() {
  late FakeSpeechSynthesis voice;
  late TestRuntime phone;

  Future<void> open({FakeSpeechSynthesis? speech}) async {
    voice = speech ?? FakeSpeechSynthesis();
    phone = await TestRuntime.open(
      tearDown: addTearDown,
      host: FakeHost(speechSynthesis: voice),
    );
  }

  String resultOf(int request) => phone.model.requests[request].messages
      .expand((message) => message.parts)
      .whereType<ToolResultPart>()
      .last
      .parts
      .whereType<TextPart>()
      .first
      .text;

  test('the sound file is handed to the user', () async {
    await open();
    phone.model
      ..calls('text_to_speech', {
        'text': 'Bom dia, está tudo pronto',
        'language': 'pt-PT',
      })
      ..says('There you are.');
    final end = await phone.ask('Say it for me');
    expect(voice.said, [
      (text: 'Bom dia, está tudo pronto', language: 'pt-PT'),
    ]);
    final file = end.media.single;
    expect(file.mimeType, 'audio/mp4');
    expect(file.name, 'speech-bom-dia-está-tudo.m4a');
    final place = RegExp(r'to hear it: (\S+)').firstMatch(resultOf(1))![1]!;
    final workspace = phone.runtime.agents.defaultAgent.workspace;
    expect(File('$workspace/$place').existsSync(), isTrue);
  });

  test('a program that asks over the API only gets its name', () async {
    await open();
    final made = await phone.runtime.sessions.create(
      const NewSession(requestId: 'r', source: SessionSource.api),
      by: Principal.owner,
    );
    phone.model
      ..calls('text_to_speech', {'text': 'Good morning'})
      ..says('There you are.');
    await phone.ask('Say it for me', sessionId: made.id);
    expect(resultOf(1), contains('it gets only the name'));
    expect(resultOf(1), isNot(contains('gets to hear')));
  });

  test('a phone that cannot say it, and a text that is too long', () async {
    await open(speech: FakeSpeechSynthesis()..isMute = true);
    phone.model
      ..calls('text_to_speech', {'text': 'Hello'})
      ..calls('text_to_speech', {'text': 'a' * 3001})
      ..says('Sorry.');
    final end = await phone.ask('Say it');
    expect(end.media, isEmpty);
    expect(resultOf(1), contains('could not say this'));
    expect(resultOf(2), contains('longer than 3000'));
    expect(voice.said, hasLength(1));
  });

  test('a computer without a voice does not offer it', () async {
    phone = await TestRuntime.open(tearDown: addTearDown);
    phone.model.says('Hi.');
    await phone.ask('Hi');
    expect(
      phone.model.requests.single.tools.map((tool) => tool.name),
      isNot(contains('text_to_speech')),
    );
  });
}
