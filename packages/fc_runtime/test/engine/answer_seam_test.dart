import 'package:fc_runtime/src/engine/answer_seam.dart';
import 'package:fc_runtime/src/engine/texts.dart';

import 'support/engine.dart';

const String _begun =
    'The train leaves at 9:40 from platform 7. Take the blue line to Cen';

/// What people read of [next] when it arrives letter by letter.
String _shown(String shown, String next) {
  final seam = AnswerSeam(shown);
  return [for (final letter in next.split('')) seam.add(letter)].join() +
      seam.end();
}

void main() {
  group('what is read after', () {
    final cases = {
      'the last sentence once more': (
        'from platform 7. Take the blue line to Central Station.',
        'tral Station.',
      ),
      'the whole answer from the beginning': (
        '${_begun}tral Station.',
        'tral Station.',
      ),
      'the same again and nothing else': (
        'from platform 7. Take the blue line to Cen',
        '',
      ),
      'a new word': ('Central Station.', '\nCentral Station.'),
      'a few words that are the same by chance': (
        'line to Central Station.',
        '\nline to Central Station.',
      ),
      'the beginning of a sentence that is there': (
        'Take the blue line to the harbor.',
        '\nTake the blue line to the harbor.',
      ),
      'a blank': (' Central Station.', ' Central Station.'),
      'nothing': ('', ''),
    };
    cases.forEach((name, texts) {
      final (next, expected) = texts;
      test(name, () {
        expect(_shown(_begun, next), expected);
      });
    });

    test('a list', () {
      expect(
        _shown('1. Open the settings\n2. Choose Wi-Fi', '3. Tap the name'),
        '\n3. Tap the name',
      );
    });
  });

  test('a repetition is found as far back as it is held back', () {
    final text = List.generate(80, (i) => 'word$i').join('-');
    final far = text.substring(text.length - AnswerSeam.mostRepeated - 1);
    final near = text.substring(text.length - AnswerSeam.mostRepeated);
    expect(_shown(text, '$near!'), '!');
    expect(_shown(text, '$far!'), '\n$far!');
  });

  test('nothing is held back that cannot be a repetition', () {
    expect(AnswerSeam(_begun).add('Q'), '\nQ');
    expect(AnswerSeam('Short').add('S'), '\nS');
  });

  group('a turn whose connection broke', () {
    const again = ' blue line to Central Station and change there.';
    const cut =
        'It leaves at 9:40 from platform 7. Take the blue line to '
        'Central';

    test('shows what the model repeats once', () async {
      final engine = TestEngine(
        llm: FakeLlm(
          replies: [
            FakeLlm.fail(LlmFailure.network, partial: cut),
            FakeLlm.say('platform 7. Take the$again', chunk: 3),
            FakeLlm.say('Platform 9.'),
          ],
        ),
      );
      final session = await engine.newSession();
      final end = await engine.ask(session.id, 'How do I get home?');
      expect(end.text, '$cut Station and change there.');
      final text = engine.events.whereType<TextStreamed>();
      expect(text.map((event) => event.text).join(), end.text);
      expect(engine.transcript(session.id), [
        'user: How do I get home?',
        'assistant: ${end.text}',
      ]);
      // The model reads what it wrote, as it wrote it.
      await engine.ask(session.id, 'And back?');
      expect(engine.lastMessages.sublist(1, 4), [
        'assistant: $cut',
        'user: ${Nudge.networkCut}',
        'assistant: platform 7. Take the$again',
      ]);
    });

    test('goes on when it breaks again in the repetition', () async {
      final engine = TestEngine(
        llm: FakeLlm(
          replies: [
            FakeLlm.fail(LlmFailure.network, partial: cut),
            FakeLlm.fail(
              LlmFailure.network,
              partial: 'platform 7. Take the blue line to Central',
            ),
            FakeLlm.say(' Station.'),
          ],
        ),
      );
      final session = await engine.newSession();
      final end = await engine.ask(session.id, 'How do I get home?');
      expect(end.status, TurnStatus.complete);
      expect(end.text, '$cut Station.');
    });

    test('is over when the model only repeats the end', () async {
      final engine = TestEngine(
        llm: FakeLlm(
          replies: [
            FakeLlm.fail(LlmFailure.network, partial: '$cut Station.'),
            FakeLlm.say('Take the blue line to Central Station.'),
          ],
        ),
      );
      final session = await engine.newSession();
      final end = await engine.ask(session.id, 'How do I get home?');
      expect(end.text, '$cut Station.');
      expect(engine.llm.requests, hasLength(2));
    });

    test('puts no words together', () async {
      final engine = TestEngine(
        llm: FakeLlm(
          replies: [
            FakeLlm.fail(LlmFailure.network, partial: 'Take the blue line to'),
            FakeLlm.say('Central Station.'),
          ],
        ),
      );
      final session = await engine.newSession();
      final end = await engine.ask(session.id, 'How do I get home?');
      expect(end.text, 'Take the blue line to\nCentral Station.');
    });

    test('shows the same after a crash', () async {
      final home = newHome();
      final first = TestEngine(
        home: home,
        llm: FakeLlm(
          replies: [
            FakeLlm.fail(LlmFailure.network, partial: cut),
            FakeLlm.fail(
              LlmFailure.network,
              partial: 'platform 7. Take the blue line to Central',
            ),
            FakeLlm.hang(),
          ],
        ),
      );
      final session = await first.newSession();
      final admission = await first.submit(session.id, 'How do I get home?');
      await first.until(() => first.llm.requests.length == 3);
      final second = TestEngine(
        home: crashImage(home, 'image'),
        llm: FakeLlm(replies: [FakeLlm.say('platform 7. Take the$again')]),
      );
      final end = await second.turnEnd(admission.id);
      expect(end.text, '$cut Station and change there.');
    });
  });
}
