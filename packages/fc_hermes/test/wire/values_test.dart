import 'package:fc_hermes/fc_hermes.dart';
import 'package:test/test.dart';

void main() {
  test('several chosen values stay several, whatever is in them', () {
    const values = ['Oslo, Norway', 'Rome'];
    final answer = ClarifyQuestion.joinAnswers(values);
    expect(answer, '["Oslo, Norway","Rome"]');
    expect(ClarifyQuestion.splitAnswer(answer), values);
    expect(ClarifyQuestion.splitAnswer('Oslo, Norway'), ['Oslo, Norway']);
    expect(ClarifyQuestion.splitAnswer('3'), ['3']);
  });

  group('completions', () {
    HermesCompletions of(String typed, int from, String text) =>
        HermesCompletions.fromJson({
          'items': [
            {'text': text},
          ],
          'replace_from': from,
        }, typed: typed);

    String accepted(String typed, HermesCompletions completions) =>
        typed.replaceRange(
          completions.replaceFrom,
          null,
          completions.items.single.text,
        );

    test('replace the right place behind emoji', () {
      const typed = '/title \u{1F600}\u{1F600} ab';
      expect(
        accepted(typed, of(typed, 10, 'abc')),
        '/title \u{1F600}\u{1F600} abc',
      );
    });

    test('do not double the slash', () {
      expect(accepted('/lo', of('/lo', 1, '/logs')), '/logs');
      expect(accepted('/he', of('/he', 1, 'help')), '/help');
      expect(accepted('/x /ho', of('/x /ho', 3, '/home')), '/x /home');
    });

    test('of a place that does not exist go to the end', () {
      expect(of('/a', 99, 'b').replaceFrom, 2);
      expect(of('/a', -1, 'b').replaceFrom, 0);
    });
  });

  test('one unreadable prompt does not spoil a snapshot', () {
    final snapshot = HermesSnapshot.fromJson({
      'session_id': 'a',
      'messages': <Object?>[],
      'prompts': [
        {
          'kind': 'clarify',
          'prompt_id': 'p1',
          'questions': [<String, Object?>{}],
        },
        {'kind': 'approval'},
        {'kind': 'approval', 'prompt_id': 'p2', 'command': 'ls'},
        {'kind': 'something new'},
      ],
    });
    expect(snapshot.prompts.single.promptId, 'p2');
  });

  test('a turn that waits for the user is running', () {
    for (final (status, isRunning) in [
      ('working', true),
      ('waiting', true),
      ('running', true),
      ('idle', false),
    ]) {
      final row = HermesSessionRow.fromJson({'id': 'a', 'status': status});
      expect(row.isRunning, isRunning, reason: status);
    }
  });

  test('a time beyond all measure is no time', () {
    final event = HermesEvent.decode('free_tier.challenge', {
      'url': 'https://example.com',
      'expires_in': 1e303,
    });
    expect((event as VerificationEvent).expiresIn, isNull);
  });
}
