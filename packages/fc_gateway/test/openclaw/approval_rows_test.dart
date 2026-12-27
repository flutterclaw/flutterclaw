import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/src/openclaw/encode/prompts.dart';
import 'package:fc_openclaw/fc_openclaw.dart' as client;
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import '../support/prompt_cards.dart';

void main() {
  JsonMap rowOf(ApprovalPrompt prompt) => approvalRow(
    prompt,
    place: (sessionKey: 'agent:default:main', runId: 'r1'),
    scrub: (text) => text,
    say: const Phrases(),
  );

  test('says what "always" covers where every client shows it', () {
    final row = rowOf(
      cardOf('terminal', action: 'git push', scopeLabel: 'git commands'),
    );
    final seen = client.ApprovalRequest.tryParse(
      row,
      client.ApprovalKind.exec,
    )!;
    expect(seen.command, 'git push');
    expect(seen.toolName, 'terminal');
    expect(seen.warning, 'It is why.\n“Always” also allows: git commands');
    expect(seen.decisions, contains(client.ApprovalDecision.allowAlways));
  });

  test('a card without "always" does not talk about it', () {
    final seen = client.ApprovalRequest.tryParse(
      rowOf(cardOf('calendar')),
      client.ApprovalKind.exec,
    )!;
    expect(seen.warning, 'It is why.');
    expect(
      seen.decisions,
      isNot(contains(client.ApprovalDecision.allowAlways)),
    );
  });

  test('tells the sandbox from the phone', () {
    String? hostOf(ActionFacts facts) =>
        rowOf(cardOf('terminal', facts: facts)).object('request')!.str('host');
    expect(
      hostOf(const ActionFacts(runsOn: ShellExecutor.placeName)),
      'sandbox',
    );
    expect(hostOf(const ActionFacts()), 'gateway');
  });
}
