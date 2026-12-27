import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/local/this_phone.dart';

import '../../support/app_harness.dart';
import 'help.dart';

void main() {
  late TestApp app;
  setUp(() => app = TestApp()..fillWithSamples());
  AgentProfile agent(String id) =>
      app.thisPhone.agents.all.value.firstWhere((agent) => agent.id == id);

  final page = at(const [AskingSpot('phone', 'default')]);

  testWidgets('never only after a warning', (tester) async {
    await app.pump(tester, at: page);
    await tester.reach('Never');
    expect(app.asked, isEmpty);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(agent('default').approvalMode, ApprovalMode.manual);

    await tester.reach('Never');
    await tester.tap(find.text('Never ask'));
    await tester.pumpAndSettle();
    expect(agent('default').approvalMode, ApprovalMode.off);
  });

  testWidgets('what counts in routines stays when nothing is asked', (
    tester,
  ) async {
    app.thisPhone.agents.all.value = [
      agent('default').copyWith(approvalMode: ApprovalMode.off),
    ];
    await app.pump(tester, at: page);
    expect(find.text('Always allowed'), findsOneWidget);
    await tester.reach('Take back');
    // It does not ask again.
    expect(find.text('Taken back'), findsOneWidget);
    app.thisPhone.agents.rules.value = const [];
    await tester.pumpAndSettle();
    expect(find.text('Always allowed'), findsNothing);
  });

  testWidgets('a permission is taken back once', (tester) async {
    await app.pump(tester, at: page);
    final button = find.text('Take back').first;
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.tap(button, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(app.asked, ['remove rule rule-1']);
    expect(find.text('See your calendar'), findsNothing);
    expect(find.text('Run ls *'), findsOneWidget);
  });

  testWidgets('a rule cannot hide what it allows', (tester) async {
    app.thisPhone.agents.rules.value = [
      ApprovalRule(
        id: 'r',
        agentId: 'default',
        toolName: 'terminal',
        scope: 'x',
        label: 'Run ls\u202E fr- mr',
        createdAt: app.now,
      ),
    ];
    await app.pump(tester, at: page);
    expect(find.textContaining('\u202E'), findsNothing);
    expect(find.textContaining('Run ls'), findsOneWidget);
  });

  testWidgets('a permission for one routine names it', (tester) async {
    app.thisPhone.agents.rules.value = [
      for (final routine in ['briefing', 'unknown'])
        ApprovalRule(
          id: routine,
          agentId: 'default',
          routineId: routine,
          toolName: 'calendar',
          scope: '',
          label: 'calendar in the routine "$routine"',
          createdAt: app.now,
        ),
    ];
    await app.pump(tester, at: page);
    expect(find.text('Calendar'), findsNWidgets(2));
    expect(find.text('Only in the routine “Morning briefing”'), findsOneWidget);
    expect(find.text('Only in a routine'), findsOneWidget);
    await tester.reach('Take back');
    // Nobody is there to ask.
    expect(find.text('Taken back'), findsOneWidget);
  });

  testWidgets('only the rules of this agent', (tester) async {
    await app.pump(tester, at: at(const [AskingSpot('phone', 'nova')]));
    expect(find.text('See your calendar'), findsNothing);
    expect(find.text('Nothing yet'), findsOneWidget);
    expect(find.text('For all agents'), findsNothing);
  });

  testWidgets('a rule for all agents is removed, and put back', (tester) async {
    const rules = {'web_search': 'deny', 'mcp-*': 'ask'};
    final settings = app.thisPhone.settings..['approvals.tools'] = rules;
    await app.pump(tester, at: at(const [AskingSpot('phone', 'nova')]));
    await tester.scrollUntilVisible(find.text('mcp-*'), 200);
    expect(find.text('Asks every time'), findsOneWidget);
    expect(find.text('Never allowed'), findsOneWidget);

    await tester.reach('Remove');
    expect(settings['approvals.tools'], {'mcp-*': 'ask'});
    expect(find.text('Searching the web'), findsNothing);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(settings['approvals.tools'], rules);
    expect(find.text('Searching the web'), findsOneWidget);
  });
}
