import 'package:fc_channels/fc_channels.dart';
import 'package:fc_channels/testing.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart' show ShiftedClock;
import 'package:test/test.dart';

import 'support/light.dart';

JsonMap _ask(List<JsonMap> questions) => {'questions': questions};

void main() {
  group('a question', () {
    test('is answered by a button', () async {
      final bench = await openWithLight();
      bench.phone.model
        ..calls(
          'clarify',
          _ask([
            {
              'question': 'Which color?',
              'choices': ['Red', 'Blue'],
            },
          ]),
        )
        ..says('Blue it is.');
      await bench.channel.receive('Paint');
      await bench.until(() => bench.channel.questions.isNotEmpty);
      await bench.channel.press('Blue');
      await bench.sent(1);
      final result = await bench.phone.next<ToolCompleted>();
      expect(result.result.text, contains('"user_response":"Blue"'));
      expect(bench.channel.questions.single.closedWith, 'Which color?\n\nBlue');
    });

    test('is answered by the next message, one after the other', () async {
      final bench = await openWithLight(hasButtons: false);
      bench.phone.model
        ..calls(
          'clarify',
          _ask([
            {
              'question': 'Which color?',
              'choices': ['Red', 'Blue'],
            },
            {'question': 'How many?'},
          ]),
        )
        ..says('Fine.');
      await bench.channel.receive('Paint');
      await bench.sent(1);
      expect(
        bench.texts.last,
        'Which color? (1/2)\n\n1. Red\n2. Blue\n\n'
        'Answer with a number, or in your own words.',
      );
      await bench.channel.receive('2');
      await bench.sent(2);
      expect(bench.texts.last, 'How many? (2/2)');
      await bench.channel.receive('Seven');
      await bench.sent(3);
      final result = await bench.phone.next<ToolCompleted>();
      expect(result.result.text, contains('"user_response":"Blue"'));
      expect(result.result.text, contains('"user_response":"Seven"'));
      expect(bench.texts.last, 'Fine.');
      expect(bench.phone.model.requests, hasLength(2));
    });

    test('in a group is for the one who asked, without a mention', () async {
      final bench = await openWithLight();
      bench.phone.model
        ..calls(
          'clarify',
          _ask([
            {
              'question': 'Which color?',
              'choices': ['Red', 'Blue'],
            },
          ]),
        )
        ..says('Fine.');
      await bench.channel.receive('Paint', group: 'g');
      await bench.until(() => bench.channel.questions.isNotEmpty);
      await bench.channel.receive(
        'Red!',
        group: 'g',
        from: 'ben',
        isForUs: false,
      );
      await bench.channel.press('Red', group: 'g', from: 'ben');
      await pumpEventQueue();
      expect(bench.phone.runtime.interactions.open(), hasLength(1));
      await bench.channel.receive('blue', group: 'g', isForUs: false);
      final result = await bench.phone.next<ToolCompleted>();
      expect(result.result.text, contains('"user_response":"Blue"'));
    });

    test('is withdrawn when something else comes', () async {
      final bench = await openWithLight();
      bench.phone.model
        ..calls(
          'clarify',
          _ask([
            {'question': 'Which color?'},
          ]),
        )
        ..says('All right.')
        ..says('A nice photo.');
      await bench.channel.receive('Paint');
      await bench.sent(1);
      await bench.channel.receive(
        'Look',
        files: [
          IncomingFile(
            name: 'a.txt',
            mimeType: 'text/plain',
            open: (_) => Stream.value([65]),
          ),
        ],
      );
      await bench.sent(3);
      expect(bench.texts.skip(1), ['All right.', 'A nice photo.']);
    });

    test('whose time ran out in a sleep does not swallow a message', () async {
      final clock = ShiftedClock();
      final bench = await openWithLight(hasButtons: false, clock: clock);
      bench.phone.model
        ..calls(
          'clarify',
          _ask([
            {'question': 'Which color?'},
          ]),
        )
        ..says('Never mind.')
        ..says('Green, then.');
      await bench.channel.receive('Paint');
      await bench.sent(1);
      clock.offset = const Duration(hours: 1);
      await bench.channel.receive('Green', at: clock.now());
      await bench.until(() => bench.texts.contains('Green, then.'));
      expect(
        bench.texts,
        contains('The question is closed.\nNobody answered in time.'),
      );
      expect(
        bench.phone.model.requests.last.messages.last.text,
        endsWith('Green'),
      );
    });

    test('keeps the answers that came before the time was over', () async {
      final clock = ShiftedClock();
      final bench = await openWithLight(hasButtons: false, clock: clock);
      bench.phone.model
        ..calls(
          'clarify',
          _ask([
            {'question': 'Where do you want to go?'},
            {'question': 'When?'},
            {'question': 'With how many people?'},
          ]),
        )
        ..says('Two, I think.')
        ..says('Three, then.');
      await bench.channel.receive('Plan a trip');
      await bench.sent(1);
      await bench.channel.receive('Lisbon');
      await bench.sent(2);
      await bench.channel.receive('In May');
      await bench.sent(3);
      clock.offset = const Duration(hours: 1);
      await bench.channel.receive('Three', at: clock.now());
      await bench.until(() => bench.texts.contains('Three, then.'));
      final result = await bench.phone.next<ToolCompleted>();
      expect(
        result.result.text,
        allOf(contains('"Lisbon"'), contains('"In May"')),
      );
      expect(
        bench.texts,
        contains(
          'The question is closed.\n'
          'Time is up. The answers given so far count.',
        ),
      );
    });

    test('keeps each answer readable when an old button is tapped', () async {
      final bench = await openWithLight();
      bench.phone.model.calls(
        'clarify',
        _ask([
          {
            'question': 'Which color?',
            'choices': ['Red', 'Blue'],
          },
          {
            'question': 'How many?',
            'choices': ['One', 'Two'],
          },
        ]),
      );
      await bench.channel.receive('Paint');
      await bench.until(() => bench.channel.questions.length == 1);
      final first = bench.channel.questions.single;
      final red = first.buttons.first.value;
      await bench.channel.press('Red');
      await bench.until(() => bench.channel.questions.length == 2);
      await bench.channel.deliver(
        ButtonPressed(
          id: 'again',
          chat: FakeChannel.chat(),
          sender: const SenderRef(id: 'ana'),
          at: DateTime.now().toUtc(),
          value: red,
          messageId: first.id,
        ),
      );
      await pumpEventQueue();
      expect(first.closedWith, 'Which color? (1/2)\n\nRed');
      expect(bench.phone.runtime.interactions.open(), hasLength(1));
    });

    test('that is over says so where there are no buttons', () async {
      final bench = await openWithLight(hasButtons: false);
      bench.phone.model.calls(
        'clarify',
        _ask([
          {'question': 'Which color?'},
        ]),
      );
      await bench.channel.receive('Paint');
      await bench.sent(1);
      final session = bench.phone.runtime.sessions.active.single;
      await bench.phone.runtime.prompts.interrupt(session.id);
      await bench.sent(2);
      expect(bench.texts.last, 'The question is closed.\nNot needed any more.');
      // What comes now is a new message.
      bench.phone.model.says('Hello.');
      await bench.channel.receive('Green');
      await bench.sent(3);
      expect(bench.texts.last, 'Hello.');
    });
  });
}
