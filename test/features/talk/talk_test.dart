import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_client/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/speech.dart';
import 'package:flutterclaw/features/talk/hearer.dart';
import 'package:flutterclaw/features/talk/spoken.dart';
import 'package:flutterclaw/features/talk/talk.dart';

import '../../support/fake_services.dart';
import 'manual_timers.dart';

final _words = TalkWords(
  spoken: SpokenWords(code: '<code>', table: (rows) => '<table $rows>'),
  needsYou: '<needs you>',
  files: (count) => '<$count files>',
  rest: (reason) => '<${reason.name}>',
);

/// A conversation with everything around it.
final class _World {
  _World({bool canSteer = true, bool isUp = true}) {
    if (!isUp) machine.link.value = const LinkNoNetwork();
    chat.pace = Duration.zero;
    talk = Talk(
      speech: speech,
      chat: chat,
      words: _words,
      canSteer: () => canSteer,
      timers: timers.call,
    );
    addTearDown(talk.close);
  }

  final FakeMachine machine = FakeMachine(id: 'studio', name: 'Studio');
  late final FakeChat chat = machine.addChat(title: 'A chat');
  final FakeSpeech speech = FakeSpeech();
  final ManualTimers timers = ManualTimers();
  late final Talk talk;

  TalkState get now => talk.state.value;
  TalkPhase get phase => now.phase;
  List<String> get lines => [
    for (final line in now.lines) '${line.isUser ? '>' : '<'} ${line.text}',
  ];
  bool get isMicOn => speech.isListening;

  Future<void> start() {
    talk.start();
    return settle();
  }

  /// Lets everything happen that needs no time.
  Future<void> settle() async {
    for (var i = 0; i < 30; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  void utter(String text) => speech.listening!.text.value = text;

  Future<void> say(String text) async {
    utter(text);
    await settle();
    await speech.listening!.finish();
    await settle();
  }

  Future<void> tap() {
    talk.tap();
    return settle();
  }

  Future<void> pass(Duration time) {
    timers.advance(time);
    return settle();
  }

  /// The voice needs time from now on.
  void speakSlowly() => speech.reading = Completer();

  /// Finishes the sentence that is being said.
  Future<void> spoken() async {
    final reading = speech.reading!;
    speech.reading = Completer();
    reading.complete();
    await settle();
  }

  AgentReply reply(LiveText live, {String id = 'r1'}) =>
      AgentReply(id: id, live: live);
}

ApprovalAsk _approval(String id, ChatRef chat) =>
    ApprovalAsk(id: id, chat: chat, toolName: 'terminal', action: 'ls');

Matcher _rests(TalkRest reason) =>
    isA<Resting>().having((phase) => phase.reason, 'reason', reason);

void main() {
  test('a tone says that it begins, and one that it ends', () async {
    final world = _World();
    await world.start();
    expect(world.speech.tones, [CallTone.begun]);
    await world.say('Hello');
    world.talk
      ..away()
      ..back();
    await world.settle();
    expect(world.speech.tones, [CallTone.begun]);
    world.talk.close();
    expect(world.speech.tones, CallTone.values);
  });

  test('no tone for a talk without a microphone', () async {
    final world = _World();
    world.speech.obstacle = SpeechObstacle.notAllowed;
    await world.start();
    world.talk.close();
    expect(world.speech.tones, isEmpty);
  });

  test('a microphone that fails unexpectedly can be tried again', () async {
    final world = _World();
    world.speech.failure = StateError('broken');
    await world.start();
    expect(
      world.phase,
      isA<Blocked>().having((p) => p.obstacle, 'obstacle', SpeechObstacle.busy),
    );
    world.speech.failure = null;
    await world.tap();
    expect(world.phase, isA<Hearing>());
  });

  group('hears, sends, answers', () {
    test('and hears again', () async {
      final world = _World();
      world.chat.scripts = [
        [const Answer('It is warm. Take a hat.')],
        [const Answer('You are welcome.')],
      ];
      await world.start();
      expect(world.phase, isA<Hearing>());
      expect(world.isMicOn, isTrue);
      expect(world.speech.isInTalk, isTrue);

      await world.say('How is the weather?');
      expect(world.chat.sent.single.text, 'How is the weather?');
      expect(world.speech.said, ['It is warm.', 'Take a hat.']);
      expect(world.lines, [
        '> How is the weather?',
        '< It is warm. Take a hat.',
      ]);
      expect(world.phase, isA<Hearing>());
      expect(world.speech.listenings, 2);

      await world.say('Thank you');
      expect(world.chat.sent, hasLength(2));
      expect(world.speech.said.last, 'You are welcome.');
      expect(world.phase, isA<Hearing>());
    });

    test('what is being said can be read at once', () async {
      final world = _World();
      await world.start();
      world.utter('How is');
      await world.settle();
      expect(world.lines, ['> How is']);
      world.utter('How is the weather');
      await world.settle();
      expect(world.lines, ['> How is the weather']);
      expect(world.chat.sent, isEmpty);
    });

    test('begins to speak while the answer is written', () async {
      final world = _World()..chat.scripts = [];
      await world.start();
      await world.say('Tell me');
      final live = LiveText();
      world.chat
        ..update(isRunning: true)
        ..add(world.reply(live));
      await world.settle();
      expect(world.phase, isA<Thinking>());
      world.speakSlowly();
      live.add('First things first. Then ');
      await world.settle();
      expect(world.phase, isA<Speaking>());
      expect(world.speech.said, ['First things first.']);
      await world.spoken();
      expect(world.phase, isA<Thinking>());
      expect(world.isMicOn, isFalse);
      live.add('comes the rest.');
      live.finish();
      world.chat
        ..put(AgentReply(id: 'r1', text: live.text))
        ..update(isRunning: false);
      await world.settle();
      expect(world.speech.said, [
        'First things first.',
        'Then comes the rest.',
      ]);
      await world.spoken();
      expect(world.phase, isA<Hearing>());
    });

    test('says again only what is new when the text changes', () async {
      final world = _World()..chat.scripts = [];
      await world.start();
      await world.say('Tell me');
      final live = LiveText();
      world.chat
        ..update(isRunning: true)
        ..add(world.reply(live));
      live.add('One. Two. Th');
      await world.settle();
      live.replace('One. Two. Three. Fo');
      await world.settle();
      live.add('ur.');
      live.finish();
      await world.settle();
      expect(world.speech.said, ['One.', 'Two.', 'Three.', 'Four.']);
    });

    test(
      'says what the agent mentions while it works, and what it made',
      () async {
        final world = _World();
        world.chat.scripts = [
          [
            const SayInBetween('I will look it up.'),
            const Answer(
              'Here it is.',
              files: [FakeFile(id: 'f', name: 'a.png', mimeType: 'image/png')],
            ),
          ],
        ];
        await world.start();
        await world.say('Draw a cat');
        expect(world.speech.said, [
          'I will look it up.',
          'Here it is.',
          '<1 files>',
        ]);
      },
    );

    test('is silent about what was in the chat before', () async {
      final world = _World();
      world.chat
        ..add(const UserMessage(id: 'old', text: 'Hi'))
        ..add(const AgentReply(id: 'older', text: 'An old answer.'));
      await world.start();
      world.chat.add(const AgentReply(id: 'loaded', text: 'Another one.'));
      await world.settle();
      expect(world.speech.said, isEmpty);
      await world.say('And now?');
      expect(world.speech.said, ['Done.']);
    });

    test('keeps only the last lines', () async {
      final world = _World();
      await world.start();
      for (var i = 0; i < 20; i++) {
        await world.say('Number $i');
      }
      expect(world.now.lines.length, lessThanOrEqualTo(13));
      expect(world.lines.last, '< Done.');
    });
  });

  group('the user interrupts', () {
    test('the voice', () async {
      final world = _World();
      world.chat.scripts = [
        [const Answer('One. Two. Three. Four.')],
        [const Answer('Fine.')],
      ];
      await world.start();
      world.speakSlowly();
      await world.say('Count');
      expect(world.phase, isA<Speaking>());
      expect(world.isMicOn, isFalse);
      await world.tap();
      expect(world.phase, isA<Hearing>());
      expect(world.speech.said, ['One.', 'Two.']);
      expect(world.lines.last, '< One.');
      // The rest is not said later either.
      await world.say('Stop it');
      expect(world.speech.said, ['One.', 'Two.', 'Fine.']);
    });

    test('an answer that is still being written ends with the next '
        'message', () async {
      final world = _World()..chat.scripts = [];
      await world.start();
      await world.say('Tell me');
      final live = LiveText();
      world.chat
        ..update(isRunning: true)
        ..add(world.reply(live));
      world.speakSlowly();
      live.add('A long story begins. It');
      await world.settle();
      await world.tap();
      expect(world.chat.calls, ['send']);
      live.add(' goes on. And on. ');
      await world.settle();
      expect(world.speech.said, ['A long story begins.']);
      await world.say('Shorter');
      expect(world.chat.calls, ['send', 'stop', 'send']);
      expect(world.chat.sent.last.text, 'Shorter');
    });

    test('the agent at work, to say more', () async {
      final world = _World()..chat.scripts = [];
      await world.start();
      await world.say('Tidy up');
      world.chat.update(isRunning: true);
      await world.settle();
      await world.tap();
      expect(world.phase, isA<Hearing>());
      await world.say('But keep the photos');
      expect(world.chat.items.last, isA<UserMessage>());
      expect((world.chat.items.last as UserMessage).wasSteering, isTrue);
      expect(world.phase, isA<Thinking>());
    });

    test('on a machine that cannot hear while it works', () async {
      final world = _World(canSteer: false)..chat.scripts = [];
      await world.start();
      await world.say('Tidy up');
      world.chat.update(isRunning: true);
      await world.settle();
      await world.tap();
      await world.say('But keep the photos');
      expect((world.chat.items.last as UserMessage).send, isA<Queued>());
    });

    test('but says nothing: the agent goes on', () async {
      final world = _World()..chat.scripts = [];
      await world.start();
      await world.say('Tidy up');
      world.chat.update(isRunning: true);
      await world.settle();
      await world.tap();
      await world.pass(Talk.shortPatience);
      expect(world.phase, isA<Thinking>());
      expect(world.isMicOn, isFalse);
    });

    test('an answer that comes meanwhile waits for them', () async {
      final world = _World()..chat.scripts = [];
      await world.start();
      await world.say('Tidy up');
      world.chat.update(isRunning: true);
      await world.settle();
      await world.tap();
      world.utter('And also');
      await world.settle();
      world.chat.add(const AgentReply(id: 'r', text: 'All done.'));
      await world.settle();
      expect(world.speech.said, isEmpty);
      expect(world.phase, isA<Hearing>());
      await world.speech.listening!.finish();
      await world.settle();
      expect(world.speech.said, ['All done.']);
    });

    test('a tap while listening means that everything is said', () async {
      final world = _World();
      await world.start();
      await world.tap();
      expect(world.chat.sent, isEmpty);
      world.utter('Go');
      await world.settle();
      await world.tap();
      expect(world.chat.sent.single.text, 'Go');
    });
  });

  group('silence', () {
    test('ends listening, and a tap goes on', () async {
      final world = _World();
      await world.start();
      await world.pass(Hearer.patience - const Duration(seconds: 1));
      expect(world.phase, isA<Hearing>());
      await world.pass(const Duration(seconds: 1));
      expect(world.phase, _rests(TalkRest.quiet));
      expect(world.isMicOn, isFalse);
      expect(world.speech.isInTalk, isFalse);
      expect(world.timers.active, 0);
      await world.tap();
      expect(world.phase, isA<Hearing>());
      expect(world.isMicOn, isTrue);
    });

    test('is measured from the last word', () async {
      final world = _World();
      await world.start();
      await world.pass(const Duration(seconds: 20));
      world.utter('Well');
      await world.settle();
      await world.pass(const Duration(seconds: 20));
      expect(world.phase, isA<Hearing>());
      // A recognizer that never ends by itself.
      await world.pass(const Duration(seconds: 10));
      expect(world.chat.sent.single.text, 'Well');
    });

    test(
      'a recognizer that gives up is started again, but not for ever',
      () async {
        final world = _World();
        await world.start();
        await world.speech.listening!.finish();
        await world.settle();
        expect(world.phase, isA<Hearing>());
        expect(world.speech.listenings, 2);
        // Being started again is not a sign of life.
        await world.pass(Hearer.patience);
        expect(world.phase, _rests(TalkRest.quiet));

        await world.tap();
        for (var i = 0; i < 20 && world.isMicOn; i++) {
          await world.speech.listening!.finish();
          await world.settle();
        }
        expect(world.phase, _rests(TalkRest.quiet));
      },
    );
  });

  group('muted', () {
    test('nobody hears, and nothing runs', () async {
      final world = _World();
      await world.start();
      world.talk.mute(isMuted: true);
      await world.settle();
      expect(world.phase, isA<Hearing>());
      expect(world.now.isMuted, isTrue);
      expect(world.isMicOn, isFalse);
      expect(world.timers.active, 0);
      expect(world.speech.isInTalk, isFalse);
      world.talk.mute(isMuted: false);
      await world.settle();
      expect(world.isMicOn, isTrue);
    });

    test('what was half said is still there afterwards', () async {
      final world = _World();
      await world.start();
      world.utter('Call Mum');
      await world.settle();
      world.talk.mute(isMuted: true);
      await world.settle();
      expect(world.lines, ['> Call Mum']);
      await world.tap();
      await world.say('at five');
      expect(world.chat.sent.single.text, 'Call Mum at five');
    });

    test('the agent finishes, and then the microphone stays off', () async {
      final world = _World();
      await world.start();
      world.speakSlowly();
      await world.say('Go');
      world.talk.mute(isMuted: true);
      await world.settle();
      expect(world.phase, isA<Speaking>());
      await world.spoken();
      expect(world.phase, isA<Hearing>());
      expect(world.isMicOn, isFalse);
    });
  });

  group('the agent asks', () {
    test('by voice, and waits for a finger', () async {
      final world = _World();
      ApprovalAsk? asked;
      world.chat.scripts = [
        [
          AskUser((id, chat) => asked = _approval(id, chat)),
          const Answer('It worked.'),
        ],
      ];
      await world.start();
      await world.say('List the files');
      expect(world.speech.said, ['<needs you>']);
      expect(world.phase, isA<Thinking>());
      expect(world.now.ask?.ask, asked);
      expect(world.isMicOn, isFalse);
      // A tap on the orb does not answer it.
      await world.tap();
      expect(world.isMicOn, isFalse);

      await world.chat.decide(asked!, ApprovalChoice.once);
      await world.settle();
      expect(world.speech.said, ['<needs you>', 'It worked.']);
      expect(world.now.ask, isNull);
      expect(world.phase, isA<Hearing>());
    });

    test('while the user speaks: the microphone goes off, nothing is '
        'sent as an answer', () async {
      final world = _World();
      await world.start();
      world.utter('Yes, do');
      await world.settle();
      final ask = _approval('a', world.chat.ref);
      world.chat.add(AskItem(id: 'a', ask: ask));
      await world.settle();
      expect(world.isMicOn, isFalse);
      expect(world.chat.sent, isEmpty);
      world.chat.settle(ask, choice: ApprovalChoice.deny);
      await world.settle();
      expect(world.isMicOn, isTrue);
      expect(world.lines, ['> Yes, do']);
    });

    test('and was already waiting when the conversation began', () async {
      final world = _World();
      world.chat.add(AskItem(id: 'a', ask: _approval('a', world.chat.ref)));
      await world.start();
      expect(world.now.ask, isNotNull);
      expect(world.isMicOn, isFalse);
    });
  });

  group('something is wrong', () {
    for (final obstacle in SpeechObstacle.values) {
      test('with the microphone: ${obstacle.name}', () async {
        final world = _World()..speech.obstacle = obstacle;
        await world.start();
        expect(
          world.phase,
          isA<Blocked>().having((p) => p.obstacle, 'obstacle', obstacle),
        );
        expect(world.speech.isInTalk, isFalse);
        expect(world.timers.active, 0);
        await world.tap();
        expect(world.phase, isA<Blocked>());
        world.speech.obstacle = null;
        await world.tap();
        expect(world.phase, isA<Hearing>());
      });
    }

    test('with the network, while it listens', () async {
      final world = _World();
      await world.start();
      world.speech.listening!.fail(SpeechObstacle.offline);
      await world.settle();
      expect(
        world.phase,
        isA<Blocked>().having(
          (phase) => phase.obstacle,
          'obstacle',
          SpeechObstacle.offline,
        ),
      );
      expect(world.speech.listenings, 1);
    });

    test('back from the settings it tries again by itself', () async {
      final world = _World()..speech.obstacle = SpeechObstacle.notAllowed;
      await world.start();
      world.talk.away();
      world.speech.obstacle = null;
      world.talk.back();
      await world.settle();
      expect(world.phase, isA<Hearing>());
    });

    test('the machine is gone: the message waits, and so do we', () async {
      final world = _World(isUp: false);
      await world.start();
      await world.say('Hello?');
      expect(world.phase, _rests(TalkRest.unreachable));
      expect(world.speech.said, ['<unreachable>']);
      expect(world.isMicOn, isFalse);
      final message = world.chat.items.last as UserMessage;
      world.chat
        ..put(UserMessage(id: message.id, text: message.text))
        ..update(isRunning: true);
      await world.settle();
      expect(world.phase, isA<Thinking>());
      world.chat
        ..add(const AgentReply(id: 'r', text: 'Here I am.'))
        ..update(isRunning: false);
      await world.settle();
      expect(world.speech.said.last, 'Here I am.');
      expect(world.phase, isA<Hearing>());
    });

    test('and who does not want to wait says more', () async {
      final world = _World(isUp: false);
      await world.start();
      await world.say('Hello?');
      await world.tap();
      expect(world.phase, isA<Hearing>());
      await world.say('Are you there?');
      expect(world.chat.sent, hasLength(2));
      expect(world.phase, _rests(TalkRest.unreachable));
    });

    test('a message did not arrive: a tap sends it again', () async {
      final world = _World(isUp: false);
      await world.start();
      await world.say('Hello?');
      final id = world.chat.items.last.id;
      world.chat.put(
        UserMessage(
          id: id,
          text: 'Hello?',
          send: const NotSent(Trouble(TroubleKind.tooLarge)),
        ),
      );
      await world.settle();
      expect(world.phase, _rests(TalkRest.notSent));
      await world.tap();
      expect(world.chat.calls.last, 'resend $id');
      expect(world.phase, isA<Thinking>());
    });

    test('a question about the cost is never answered with a tap', () async {
      final world = _World(isUp: false);
      await world.start();
      await world.say('Hello?');
      final id = world.chat.items.last.id;
      Future<void> ask() async {
        world.chat.put(
          UserMessage(
            id: id,
            text: 'Hello?',
            send: const NotSent(
              Trouble(
                TroubleKind.refusedByMachine,
                question: 'This costs 4 dollars. Send it?',
              ),
            ),
          ),
        );
        await world.settle();
      }

      await ask();
      expect(world.phase, _rests(TalkRest.question));
      expect(world.talk.state.value.question, 'This costs 4 dollars. Send it?');
      await world.tap();
      expect(world.chat.calls, isNot(contains('resend $id')));
      expect(world.phase, isA<Hearing>());

      await world.say('Do it all the same');
      final next = world.chat.items.last.id;
      world.chat.put(
        UserMessage(
          id: next,
          text: 'Do it all the same',
          send: const NotSent(
            Trouble(TroubleKind.refusedByMachine, question: 'Sure?'),
          ),
        ),
      );
      await world.settle();
      world.talk.agree();
      await world.settle();
      expect(world.chat.calls.last, 'resend $next');
      expect(world.phase, isA<Thinking>());
    });

    test('no answer: says so once, and a tap goes on', () async {
      final world = _World();
      world.chat.scripts = [
        [
          const Answer('Let me see.'),
          const Break(ChatFailure(id: 'x', kind: FailureKind.overloaded)),
        ],
        [const Answer('Now.')],
      ];
      await world.start();
      await world.say('Hello?');
      expect(world.speech.said, ['Let me see.', '<failed>']);
      expect(world.phase, _rests(TalkRest.failed));
      await world.tap();
      expect(world.phase, isA<Hearing>());
      await world.say('Again');
      expect(world.speech.said.last, 'Now.');
    });

    test('a turn that ends without a word', () async {
      final world = _World()..chat.scripts = [[]];
      await world.start();
      await world.say('Hush');
      expect(world.phase, isA<Hearing>());
    });
  });

  group('something else needs the sound', () {
    test(
      'a call while the agent speaks: later it says the sentence again',
      () async {
        final world = _World();
        world.chat.scripts = [
          [const Answer('One. Two. Three.')],
        ];
        await world.start();
        world.speakSlowly();
        await world.say('Count');
        await world.spoken();
        expect(world.lines.last, '< One. Two.');
        await world.speech.interrupt(SpeechBreak.interrupted);
        await world.settle();
        expect(world.phase, _rests(TalkRest.interrupted));
        expect(world.speech.isInTalk, isFalse);
        world.speech
          ..said.clear()
          ..reading = null;
        await world.tap();
        expect(world.speech.said, ['Two.', 'Three.']);
        expect(world.lines.last, '< One. Two. Three.');
      },
    );

    test('a call while the user speaks: half a sentence is not sent', () async {
      final world = _World();
      await world.start();
      world.utter('Delete all');
      await world.settle();
      await world.speech.interrupt(SpeechBreak.interrupted);
      await world.settle();
      expect(world.chat.sent, isEmpty);
      expect(world.phase, _rests(TalkRest.interrupted));
      expect(world.lines, ['> Delete all']);
      await world.tap();
      await world.say('screenshots');
      expect(world.chat.sent.single.text, 'Delete all screenshots');
    });

    test('headphones are gone: nobody else hears the answer', () async {
      final world = _World();
      world.chat.scripts = [
        [const Answer('Your results are in. They are fine.')],
      ];
      await world.start();
      world.speakSlowly();
      await world.say('Any news?');
      await world.speech.interrupt(SpeechBreak.headphonesGone);
      await world.settle();
      expect(world.phase, _rests(TalkRest.headphonesGone));
      expect(world.speech.isSpeaking.value, isFalse);
    });

    test('an answer that arrives during a call waits', () async {
      final world = _World()..chat.scripts = [];
      await world.start();
      await world.say('Go');
      world.chat.update(isRunning: true);
      await world.speech.interrupt(SpeechBreak.interrupted);
      world.chat
        ..add(const AgentReply(id: 'r', text: 'Finished.'))
        ..update(isRunning: false);
      await world.settle();
      expect(world.speech.said, isEmpty);
      await world.tap();
      expect(world.speech.said, ['Finished.']);
    });
  });

  group('the app goes away', () {
    test('and hears nothing there', () async {
      final world = _World();
      await world.start();
      world.utter('Remind me');
      await world.settle();
      world.talk.away();
      await world.settle();
      expect(world.isMicOn, isFalse);
      expect(world.speech.isInTalk, isFalse);
      expect(world.timers.active, 0);
      world.talk.back();
      await world.settle();
      expect(world.phase, isA<Hearing>());
      await world.say('of the milk');
      expect(world.chat.sent.single.text, 'Remind me of the milk');
    });

    test('an answer is read when the user is back', () async {
      final world = _World()..chat.scripts = [];
      await world.start();
      await world.say('Go');
      world.chat.update(isRunning: true);
      world.talk.away();
      world.chat
        ..add(const AgentReply(id: 'r', text: 'Finished.'))
        ..update(isRunning: false);
      await world.settle();
      expect(world.speech.said, isEmpty);
      world.talk.back();
      await world.settle();
      expect(world.speech.said, ['Finished.']);
    });

    test('a rest stays a rest', () async {
      final world = _World();
      await world.start();
      await world.pass(Hearer.patience);
      world.talk
        ..away()
        ..back();
      await world.settle();
      expect(world.phase, _rests(TalkRest.quiet));
    });
  });

  group('the end', () {
    test('turns everything off', () async {
      final world = _World();
      await world.start();
      world.talk.close();
      await world.settle();
      expect(world.isMicOn, isFalse);
      expect(world.speech.isInTalk, isFalse);
      expect(world.timers.active, 0);
      world.chat.add(const AgentReply(id: 'r', text: 'Late.'));
      await world.settle();
      expect(world.speech.said, isEmpty);
    });

    test('while the permission is asked for', () async {
      final world = _World();
      world.talk
        ..start()
        ..close();
      await world.settle();
      expect(world.isMicOn, isFalse);
    });

    test('keeps what was not sent as the draft', () async {
      final world = _World();
      const file = FakeFile(id: 'f', name: 'a.jpg', mimeType: 'image/jpeg');
      await world.start();
      world
        ..utter('A long thought')
        ..talk.addFile(file);
      await world.settle();
      world.talk.close();
      expect(world.chat.draft.value.text, 'A long thought');
      expect(world.chat.draft.value.files, [file]);
      expect(world.chat.sent, isEmpty);
    });

    test('after what was there', () async {
      final world = _World();
      world.chat.saveDraft(const ChatMessage(text: 'Written before'));
      await world.start();
      world.utter('Spoken');
      await world.settle();
      world.talk.close();
      expect(world.chat.draft.value.text, 'Written before\n\nSpoken');
    });

    test('what was written stays when something is said', () async {
      final world = _World();
      world.chat.saveDraft(const ChatMessage(text: 'Written before'));
      await world.start();
      world.utter('Spoken');
      await world.settle();
      world.talk.tap();
      await world.settle();
      expect(world.chat.sent.single.text, 'Spoken');
      expect(world.chat.draft.value.text, 'Written before');
    });
  });

  test('a picture goes along with the next words only', () async {
    final world = _World();
    const file = FakeFile(id: 'f', name: 'a.jpg', mimeType: 'image/jpeg');
    await world.start();
    world.talk.addFile(file);
    await world.settle();
    expect(world.now.fileCount, 1);
    await world.say('What is this?');
    expect(world.chat.sent.single.files, [file]);
    expect(world.now.fileCount, 0);
    await world.say('And why?');
    expect(world.chat.sent.last.files, isEmpty);
  });
}
