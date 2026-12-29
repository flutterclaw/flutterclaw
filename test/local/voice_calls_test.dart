import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/testing.dart' show FakeLiveSession, FakeLlm;
import 'package:fc_runtime/fc_runtime.dart' show MessageQuery, SessionQuery;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/local/this_phone.dart';

import 'support.dart';

/// Lives in the isolate of the agent, like everything that uses it.
late FakeLlm _model;

LlmBackend _callable({
  required ProviderDirectory providers,
  required CredentialStore credentials,
  required LlmEnvironment environment,
}) => _model = FakeLlm()
  ..live = const [
    LiveModel(
      ref: ModelRef('fake', 'live'),
      name: 'Live',
      voices: ['Kore', 'Puck'],
    ),
  ];

FakeLiveSession get _line => _model.voiceCalls.last;

const String _known = 'ada';

Future<TestPhone> _phone({bool isConnected = true}) async {
  final test = await TestPhone.start(llm: _callable);
  if (isConnected) await test.now.accounts.connect('fake', key: 'sk-secret');
  // Has no need to get to know anybody.
  await test.now.agents.create(
    const AgentDraft(id: _known, name: 'Ada', description: 'Counts'),
  );
  return test;
}

/// What the agent of [phone] has said and heard, by chat.
Future<Map<String, List<String>>> _chats(TestPhone phone) =>
    phone.now.node.value!.run((node) {
      final sessions = node.runtime.sessions;
      return {
        for (final session in sessions.list(const SessionQuery()).sessions)
          session.id: [
            for (final message
                in sessions.messages(session.id, const MessageQuery()).messages)
              '${message.role}: ${message.text}',
          ],
      };
    });

void main() {
  test('says who can hold calls, and with which voices', () async {
    final test = await _phone(isConnected: false);
    final calls = test.now.voiceCalls;
    expect(calls.setup.value, const CallSetup());
    expect(await calls.canCall(agentId: 'default'), isFalse);
    await test.now.accounts.connect('fake', key: 'sk-secret');
    final setup = await next(calls.setup, (setup) => setup.voices.isNotEmpty);
    expect(setup.providers, ['fake']);
    expect(setup.voices, ['Kore', 'Puck']);
    expect(setup.models, [(provider: 'fake', id: 'live', name: 'Live')]);
    expect(setup.model, isNull);
    expect(setup.chosen, CallChoice.automatic);
    expect(setup.voice, isNull);
    expect(await calls.canCall(agentId: 'default'), isTrue);
  });

  test('a choice is a setting', () async {
    final test = await _phone();
    final calls = test.now.voiceCalls;
    Object? stored() {
      final file = File('${test.files.home}/config.json');
      final all = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
      return all['voice_call'];
    }

    await calls.choose(CallChoice.never);
    await next(calls.setup, (setup) => setup.chosen == CallChoice.never);
    expect(await calls.canCall(agentId: 'default'), isFalse);
    await calls.choose(const CallChoice('fake'));
    await calls.chooseVoice('Puck');
    await next(calls.setup, (setup) => setup.voice == 'Puck');
    expect(calls.setup.value.chosen, const CallChoice('fake'));
    expect(stored(), {'provider': 'fake', 'voice': 'Puck'});
    await calls.chooseModel('live');
    await next(calls.setup, (setup) => setup.model == 'live');
    expect(await calls.canCall(agentId: 'default'), isTrue);
    await calls.chooseModel(null);
    await next(calls.setup, (setup) => setup.model == null);
    await calls.choose(CallChoice.automatic);
    await calls.chooseVoice(null);
    await next(calls.setup, (setup) => setup.voice == null);
    expect(stored(), anyOf(isNull, isEmpty));
  });

  test('a call is written into a new chat', () async {
    final test = await _phone();
    final call = await test.now.voiceCalls.start(
      agentId: _known,
      chatId: 'unborn-1',
      language: 'de-DE',
    );
    final events = StreamIterator(call.events);
    final node = test.now.node.value!;

    /// What was asked before has arrived.
    Future<void> arrival() => test.now.voiceCalls.canCall(agentId: _known);

    call.hear(Uint8List.fromList([1, 2, 3, 4]));
    await arrival();
    final (heard, language) = await node.run((_) {
      final request = _line.request;
      return (_line.sound.toBytes(), request.language);
    });
    expect(heard, [1, 2, 3, 4]);
    expect(language, 'de-DE');

    await node.run((_) {
      _line
        ..hears('How are you?')
        ..says('Very well.')
        ..isDone();
    });
    final seen = <CallEvent>[];
    while (seen.whereType<CallSaid>().isEmpty && await events.moveNext()) {
      seen.add(events.current);
    }
    expect(seen.whereType<CallHeard>().last.text, 'How are you?');
    expect(seen.whereType<CallSaid>().last.text, 'Very well.');
    expect(seen.whereType<CallSound>().single.pcm, hasLength(480));

    call.mute();
    await arrival();
    expect(await node.run((_) => _line.pauses), 1);
    call.hush();
    await call.end();
    expect(await node.run((_) => _line.isClosed), isTrue);
    final chats = await _chats(test);
    expect(chats.keys, [call.chatId]);
    expect(chats[call.chatId], ['user: How are you?', 'assistant: Very well.']);
  });

  test('a call without a word leaves no chat behind', () async {
    final test = await _phone();
    final call = await test.now.voiceCalls.start(agentId: _known);
    call.events.listen((_) {});
    expect((await _chats(test)).keys, [call.chatId]);
    await call.end();
    expect(await _chats(test), isEmpty);
  });

  test('a call that breaks says so', () async {
    final test = await _phone();
    final node = test.now.node.value!;
    await node.run((_) {
      _model.liveError = const LlmException(LlmFailure.auth, 'No such key');
    });
    await expectLater(
      test.now.voiceCalls.start(agentId: _known),
      throwsTrouble(TroubleKind.rejected, detail: 'No such key'),
    );
    expect(await _chats(test), isEmpty);

    final call = await test.now.voiceCalls.start(agentId: _known);
    final failed = expectLater(
      call.events,
      emitsInOrder([emitsError(isTrouble(TroubleKind.unreachable)), emitsDone]),
    );
    await node.run((_) {
      _line.fail(const LlmException(LlmFailure.network, 'gone'));
    });
    await failed;
  });

  test('a new agent has the first word, and that stays', () async {
    final test = await _phone();
    final call = await test.now.voiceCalls.start(agentId: 'default');
    final node = test.now.node.value!;
    final events = StreamIterator(call.events);
    while (await node.run((_) => _line.told.isEmpty)) {}
    expect(
      await node.run((_) => _line.told.single.text),
      contains('you speak first'),
    );
    await node.run((_) {
      _line
        ..says('Hello, I am FlutterClaw.')
        ..isDone();
    });
    while (await events.moveNext() && events.current is! CallSaid) {}
    expect((events.current as CallSaid).text, 'Hello, I am FlutterClaw.');
    await call.end();
    expect(
      (await _chats(test))[call.chatId],
      contains('assistant: Hello, I am FlutterClaw.'),
    );
    expect(test.now.agents.all.value.first.isNew, isFalse);
    expect(await test.now.agents.beginFirstConversation('default'), isNull);
  });
}
