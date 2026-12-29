import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/src/hermes/encode/open_prompt_rows.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import '../support/hermes_schemas.dart';
import '../support/prompt_cards.dart';

void main() {
  test('what goes on in the app says so, and nothing else does', () {
    JsonMap row({required bool goesOnInApp}) => approvalRow(
      cardOf('browser_ask_user', goesOnInApp: goesOnInApp),
      const Phrases(),
    );
    expect(row(goesOnInApp: true), containsPair('goes_on_in_app', true));
    expect(row(goesOnInApp: false), isNot(contains('goes_on_in_app')));
  });

  test('a message names its recipients in the fields of Hermes', () {
    final row = approvalRow(
      cardOf(
        'compose',
        action: 'Prepare a text message\nTo: +49 30 1 (Vera)\nText: Hi',
        scopeLabel: 'preparing text messages to +49 30 1',
        facts: const ActionFacts(
          operation: 'text',
          content: 'Hi',
          recipients: ['+49 30 1 (Vera)'],
          canBeUndone: true,
        ),
      ),
      const Phrases(),
      now: DateTime.utc(2027),
    );
    // Everything, for a client that knows none of the other fields.
    expect(row['command'], contains('Vera'));
    expect(row['command'], contains('Hi'));
    expect(row, containsPair('tool_name', 'compose'));
    expect(row, containsPair('tool_action', 'text'));
    expect(row, containsPair('tool_content', 'Hi'));
    expect(row, containsPair('can_be_undone', true));
    expect(row, containsPair('covers', 'preparing text messages to +49 30 1'));
    expect(row['why'], contains('preparing text messages to +49 30 1'));
    expect(row['effect'], {
      'action': 'draft',
      'recipients': ['+49 30 1 (Vera)'],
      'account': null,
      'reversible': true,
      'unreadable': isEmpty,
    });
    expect(
      HermesSchemas.shared
          .eventProblems('approval.request', row)!
          // The times of a card that waits for good.
          .where((problem) => !problem.startsWith('missing')),
      isEmpty,
    );
  });

  test('a changed file comes with the change, cut or whole', () {
    JsonMap changeOf(String diff) => approvalRow(
      cardOf(
        'patch',
        facts: ActionFacts(path: 'notes.md', diff: diff),
      ),
      const Phrases(),
    ).object('file_diff')!;
    final whole = changeOf('@@ -1 +1 @@\n-a\n+… b');
    expect(whole, containsPair('path', 'notes.md'));
    expect(whole, containsPair('partial', false));
    for (final cut in const [
      '@@ -1 +1 @@\n-old\n… 1 more line is not shown',
      '@@ -1 +1 @@\n-old\n… 40 more lines are not shown',
      '+xxxx… (600 more characters)',
    ]) {
      expect(changeOf(cut), containsPair('partial', true), reason: cut);
    }
  });

  test('nothing is claimed that is not known', () {
    final row = approvalRow(cardOf('calendar'), const Phrases());
    for (final field in const [
      'tool_action',
      'tool_content',
      'path',
      'host',
      'runs_on',
      'can_be_undone',
      'effect',
      'file_diff',
      'why',
      'covers',
    ]) {
      expect(row, isNot(contains(field)));
    }
  });

  test('only sending a message has the words of sending', () {
    for (final (operation, action) in [
      ('send', 'send'), ('delete', null), ('edit', null), //
    ]) {
      final row = pendingApprovalRow(
        cardOf(
          'send_message',
          facts: ActionFacts(operation: operation, recipients: const ['Ana']),
        ),
        const Phrases(),
      );
      expect((row['effect'] as Map?)?['action'], action);
    }
  });

  test('a deleted event is not a deletion in an account', () {
    final row = pendingApprovalRow(
      cardOf(
        'calendar',
        facts: const ActionFacts(operation: 'delete', canBeUndone: false),
      ),
      const Phrases(),
    );
    expect(row, isNot(contains('effect')));
    expect(row, containsPair('can_be_undone', false));
  });

  test('an empty content is not the same as none', () {
    final row = approvalRow(
      cardOf('http_request', facts: const ActionFacts(content: '')),
      const Phrases(),
    );
    expect(row, containsPair('tool_content', ''));
  });
}
