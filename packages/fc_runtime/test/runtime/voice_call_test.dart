import 'dart:async';
import 'dart:typed_data';

import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/testing.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

const LiveModel _voice = LiveModel(ref: ModelRef('fake', 'ears'), name: 'Ears');

const HostTool _lamp = HostTool(
  descriptor: ToolDescriptor(
    name: 'lamp',
    description: 'Switches the lamp.',
    parameters: {
      'type': 'object',
      'properties': {
        'on': {'type': 'boolean'},
      },
    },
    toolset: 'device',
    isEager: true,
    risk: ToolRisk.outbound,
  ),
);

void main() {
  late TestRuntime phone;

  setUp(() async {
    phone = await TestRuntime.open(
      tearDown: addTearDown,
      host: FakeHost(tools: [_lamp]),
    );
    phone.model.live = [_voice];
  });

  Future<_Call> call({String? sessionId}) async {
    final id = sessionId ?? (await phone.newSession(title: 'Call')).id;
    final voice = await phone.runtime.calls.start(id, by: Principal.owner);
    return _Call(phone, id, voice, phone.model.voiceCalls.last);
  }

  group('A call is offered', () {
    test('when the account of the agent can hold one', () async {
      final id = (await phone.newSession()).id;
      expect(phone.runtime.calls.offerFor(sessionId: id)?.model, _voice.ref);
      expect(
        phone.runtime.calls.offerFor(agentId: 'default')?.model,
        _voice.ref,
        reason: 'A chat that does not exist yet.',
      );
      phone.model.live = [];
      expect(phone.runtime.calls.offerFor(sessionId: id), isNull);
    });

    test('with another account only when it was chosen', () async {
      final id = (await phone.newSession()).id;
      phone.model.live = [
        const LiveModel(ref: ModelRef('other', 'ears'), name: 'Ears'),
      ];
      expect(phone.runtime.calls.offerFor(sessionId: id), isNull);
      await phone.runtime.config.patch({
        'voice_call': {'provider': 'other'},
      });
      expect(
        phone.runtime.calls.offerFor(sessionId: id),
        isNull,
        reason: 'It is not connected.',
      );
    });

    test('not when it is switched off', () async {
      final id = (await phone.newSession()).id;
      await phone.runtime.config.patch({
        'voice_call': {'provider': 'off'},
      });
      expect(phone.runtime.calls.offerFor(sessionId: id), isNull);
      await expectLater(
        phone.runtime.calls.start(id, by: Principal.owner),
        throwsA(isA<LlmException>()),
      );
    });
  });

  test('knows the agent, the conversation and the chosen voice', () async {
    await phone.runtime.config.patch({
      'voice_call': {'voice': 'Kore'},
    });
    phone.model.says('Lisbon.');
    await phone.ask('Where do I live?');
    final c = await call(sessionId: phone.sessionId);
    final request = c.live.request;
    expect(request.voice, 'Kore');
    expect(request.system, contains('# Voice call'));
    expect(
      request.system,
      startsWith(phone.model.requests.single.system.full),
      reason: 'The same agent with the same instructions.',
    );
    expect(request.tools.map((tool) => tool.name), contains('lamp'));
    expect(request.history().map((message) => message.text), [
      'Where do I live?',
      'Lisbon.',
    ]);
  });

  test('what is said becomes messages of the session', () async {
    final c = await call();
    c.live
      ..hears('What time ')
      ..hears('is it?')
      ..says('It is ')
      ..says('noon.')
      ..isDone();
    await c.turnsAre(1);
    expect(phone.transcript(c.id), [
      'user: What time is it?',
      'assistant: It is noon.',
    ]);
    expect(phone.model.requests, isEmpty, reason: 'No other model is asked.');
    expect(c.events.whereType<CallSound>(), hasLength(2));
    expect(c.events.whereType<CallHeard>().last.text, 'What time is it?');
    expect(c.events.whereType<CallSaid>().last.text, 'It is noon.');
    final session = phone.runtime.sessions.find(c.id)!;
    expect(session.usage.output, 5);
  });

  test('words that are understood late end up in their message', () async {
    final c = await call();
    c.live.says('Sunny.');
    await pumpEventQueue();
    c.live
      ..hears('And the ')
      ..hears('weather?')
      ..isDone();
    await c.turnsAre(1);
    expect(phone.transcript(c.id), [
      'user: And the weather?',
      'assistant: Sunny.',
    ]);
  });

  test('an answer to words nobody understood is kept as well', () async {
    final c = await call();
    c.live
      ..says('Pardon?')
      ..isDone();
    await c.turnsAre(1);
    expect(phone.transcript(c.id), ['user: (Spoken)', 'assistant: Pardon?']);
  });

  test('tools run after the owner allowed them on the card', () async {
    final c = await call();
    c.live
      ..hears('Light, please')
      ..says('One moment.')
      ..calls('lamp', {'on': true}, id: 'a');
    final card = await phone.next<PromptOpened>();
    await c.phaseIs(CallPhase.asking);
    expect(phone.host.tools.calls, isEmpty);
    expect(c.live.pauses, 1);

    c.voice.hear(Uint8List(320));
    expect(c.live.sound.length, 0, reason: 'A spoken yes is no approval.');

    await phone.runtime.interactions.approve(
      card.prompt.id,
      ApprovalChoice.once,
      by: Principal.owner,
    );
    await phone.until(() => c.live.answers.isNotEmpty);
    expect(phone.host.tools.calls.single.arguments, {'on': true});
    expect(c.live.answers.single.single.callId, 'a');
    expect(c.live.answers.single.single.isError, isFalse);
    c.voice.hear(Uint8List(320));
    expect(c.live.sound.length, 320);

    c.live
      ..says('The light is on.')
      ..isDone();
    await c.turnsAre(1);
    expect(phone.transcript(c.id).last, 'assistant: The light is on.');
    expect(c.phases.last, CallPhase.talking);
  });

  test('a refused tool does not run, and the model hears of it', () async {
    final c = await call();
    c.live
      ..hears('Light')
      ..calls('lamp', {'on': true});
    final card = await phone.next<PromptOpened>();
    await phone.runtime.interactions.approve(
      card.prompt.id,
      ApprovalChoice.deny,
      by: Principal.owner,
    );
    await phone.until(() => c.live.answers.isNotEmpty);
    expect(phone.host.tools.calls, isEmpty);
    expect(c.live.answers.single.single.isError, isTrue);
  });

  group('Interrupting', () {
    test('ends the answer where it was', () async {
      final c = await call();
      c.live
        ..hears('Tell me a story')
        ..says('Once upon a time')
        ..emit(const LiveInterrupted())
        ..hears('No, a joke')
        ..says('Knock knock.')
        ..isDone();
      await c.turnsAre(2);
      expect(c.events.whereType<CallHushed>(), hasLength(1));
      expect(phone.transcript(c.id), [
        'user: Tell me a story',
        'assistant: Once upon a time',
        'user: No, a joke',
        'assistant: Knock knock.',
      ]);
    });

    test('stops the tools that run', () async {
      final c = await call();
      final tool = _Slow(phone);
      c.live
        ..hears('Light')
        ..calls('lamp', {'on': true}, id: 'a');
      await phone.runtime.interactions.approve(
        (await phone.next<PromptOpened>()).prompt.id,
        ApprovalChoice.once,
        by: Principal.owner,
      );
      await tool.began;
      c.live
        ..emit(const LiveInterrupted())
        ..hears('Never mind')
        ..says('Alright.')
        ..isDone();
      await c.turnsAre(2);
      expect(phone.transcript(c.id).last, 'assistant: Alright.');
      expect(
        c.live.answers.expand((results) => results).single.callId,
        'a',
        reason: 'The model learns what became of it.',
      );
    });

    test('a tap makes it quiet until the next question', () async {
      final c = await call();
      c.live
        ..hears('Tell me a story')
        ..says('Once');
      await pumpEventQueue();
      c.voice.hush();
      c.live
        ..says(' upon a time')
        ..isDone();
      await c.turnsAre(1);
      expect(c.events.whereType<CallSound>(), hasLength(1));
      expect(phone.transcript(c.id).last, 'assistant: Once');
      c.live
        ..hears('Go on')
        ..says('There was a king.')
        ..isDone();
      await c.turnsAre(2);
      expect(c.events.whereType<CallSound>(), hasLength(2));
    });

    test('works with Stop on another screen', () async {
      final c = await call();
      c.live
        ..hears('Tell me a story')
        ..says('Once');
      await phone.next<TextStreamed>();
      await phone.runtime.prompts.interrupt(c.id);
      await c.turnsAre(1);
      expect(c.events.last, isA<CallStep>());
      expect(c.events.whereType<CallHushed>(), hasLength(1));
      expect(c.live.told.single.wantsAnswer, isFalse);
    });
  });

  test('a message that is written meanwhile is answered aloud', () async {
    final c = await call();
    final asked = await phone.submit('And in Porto?', sessionId: c.id);
    await phone.until(() => c.live.told.isNotEmpty);
    expect(c.live.told.single.text, 'And in Porto?');
    c.live
      ..says('Rain.')
      ..isDone();
    expect((await phone.endOf(asked)).text, 'Rain.');
  });

  test('a message of a stranger is not read out', () async {
    final c = await call();
    phone.model.says('Hello Ana.');
    final asked = await phone.submit(
      'Hi',
      sessionId: c.id,
      by: const Principal(
        id: 'telegram:7',
        surface: Surface.directMessage,
        label: 'Ana',
      ),
    );
    expect((await phone.endOf(asked)).text, 'Hello Ana.');
    expect(c.live.told.every((note) => !note.wantsAnswer), isTrue);
  });

  test('hanging up lets the work go on in writing', () async {
    final c = await call();
    final tool = _Slow(phone);
    c.live
      ..hears('Light')
      ..calls('lamp', {'on': true});
    await phone.runtime.interactions.approve(
      (await phone.next<PromptOpened>()).prompt.id,
      ApprovalChoice.once,
      by: Principal.owner,
    );
    await tool.began;
    phone.model.says('The light is on.');
    await c.voice.end();
    expect(c.live.isClosed, isTrue);
    tool.finish();
    await c.turnsAre(1);
    expect(phone.transcript(c.id).last, 'assistant: The light is on.');
    expect(phone.model.requests, hasLength(1));
    await c.done;
  });

  test('the last words are kept when the call ends', () async {
    final c = await call();
    c.live.hears('Remember the milk');
    await pumpEventQueue();
    await c.voice.end();
    await phone.until(() => phone.transcript(c.id).isNotEmpty);
    expect(phone.transcript(c.id), ['user: Remember the milk']);
  });

  test('a lost connection is told, and the question asked again', () async {
    final c = await call();
    c.live
      ..hears('What time is it?')
      ..emit(LiveSound(Uint8List(2)))
      ..emit(const LiveLost())
      ..emit(const LiveBack());
    await c.phaseIs(CallPhase.reconnecting);
    await phone.until(() => c.live.told.isNotEmpty);
    expect(c.live.told.single.text, endsWith('What time is it?'));
    c.live
      ..says('Noon.')
      ..isDone();
    await c.turnsAre(1);
    expect(phone.transcript(c.id), [
      'user: What time is it?',
      'assistant: Noon.',
    ]);
  });

  test('a call that breaks ends with the reason', () async {
    final c = await call();
    c.live.fail(const LlmException(LlmFailure.network, 'gone'));
    await expectLater(c.done, throwsA(isA<LlmException>()));
  });

  test('another call ends the one before', () async {
    final first = await call();
    final second = await call();
    await first.done;
    expect(first.live.isClosed, isTrue);
    expect(second.live.isClosed, isFalse);
    await phone.runtime.close();
    expect(second.live.isClosed, isTrue);
  });

  test('an answer that never comes is written instead', () async {
    final time = FakeTime();
    await time.run(() async {
      final quiet = await TestRuntime.open(
        tearDown: addTearDown,
        clock: time.clock,
      );
      quiet.model
        ..live = [_voice]
        ..says('Porto.');
      final id = (await quiet.newSession(title: 'Call')).id;
      final voice = await quiet.runtime.calls.start(id, by: Principal.owner);
      voice.events.listen((_) {});
      final asked = await quiet.submit('Where?', sessionId: id);
      final live = quiet.model.voiceCalls.single;
      await quiet.until(() => live.told.isNotEmpty);
      await time.elapse(const Duration(seconds: 50));
      expect((await quiet.endOf(asked)).text, 'Porto.');
      expect(live.told.last.text, endsWith('Porto.'));
      expect(live.told.last.wantsAnswer, isFalse);
      await voice.end();
    });
  });

  test('ends by itself when nobody speaks, and leaves no timer', () async {
    final time = FakeTime();
    await time.run(() async {
      final quiet = await TestRuntime.open(
        tearDown: addTearDown,
        clock: time.clock,
      );
      quiet.model.live = [_voice];
      final id = (await quiet.newSession(title: 'Call')).id;
      final voice = await quiet.runtime.calls.start(id, by: Principal.owner);
      var isOver = false;
      voice.events.listen((_) {}, onDone: () => isOver = true);
      await time.elapse(const Duration(minutes: 9));
      quiet.model.voiceCalls.single.hears('Hm');
      await time.elapse(const Duration(minutes: 9));
      expect(isOver, isFalse);
      await time.elapse(const Duration(minutes: 2));
      expect(isOver, isTrue);
      expect(time.running, isEmpty);
    });
  });
}

/// A tool that runs until the test says so.
final class _Slow {
  _Slow(TestRuntime phone) {
    phone.host.tools.handler = (call) async {
      _began.complete();
      final cancel = call.context.cancel;
      await Future.any<void>([_end.future, cancel.whenCancelled]);
      cancel.throwIfCancelled();
      return const ToolResult(text: 'on');
    };
  }

  final Completer<void> _began = Completer();
  final Completer<void> _end = Completer();

  Future<void> get began => _began.future;
  void finish() => _end.complete();
}

final class _Call {
  _Call(this._phone, this.id, this.voice, this.live) {
    voice.events.listen(
      events.add,
      onError: _done.completeError,
      onDone: () {
        if (!_done.isCompleted) _done.complete();
      },
    );
    _done.future.ignore();
  }

  final TestRuntime _phone;
  final String id;
  final VoiceCall voice;
  final FakeLiveSession live;
  final List<CallEvent> events = [];
  final Completer<void> _done = Completer();

  Future<void> get done => _done.future;

  List<CallPhase> get phases => [
    for (final event in events)
      if (event is CallStep) event.phase,
  ];

  Future<void> phaseIs(CallPhase phase) =>
      _phone.until(() => phases.contains(phase));

  Future<void> turnsAre(int count) => _phone.until(
    () =>
        _phone.events
            .whereType<TurnCompleted>()
            .where((end) => end.sessionId == id)
            .length ==
        count,
  );
}
