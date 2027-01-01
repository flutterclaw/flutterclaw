import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart' show Scrollable;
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
    expect(find.text('What Molty may always do'), findsOneWidget);
    expect(find.textContaining('it still asks'), findsNothing);
    await tester.reach('Take back');
    // It does not ask again.
    expect(find.text('Taken back'), findsOneWidget);
    app.thisPhone.agents.rules.value = const [];
    await tester.pumpAndSettle();
    expect(find.text('What Molty may always do'), findsNothing);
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
    expect(find.text('Calendar'), findsNothing);
    expect(find.text('Commands'), findsOneWidget);
  });

  testWidgets('a rule cannot hide what it allows', (tester) async {
    app.thisPhone.agents.rules.value = [
      ApprovalRule(
        id: 'r',
        agentId: 'default',
        toolName: 'terminal',
        scope: 'x',
        label: 'running ls\u202E fr- mr',
        createdAt: app.now,
      ),
    ];
    await app.pump(tester, at: page);
    expect(find.textContaining('\u202E'), findsNothing);
    expect(find.textContaining('Allowed: running ls'), findsOneWidget);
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
    expect(
      find.textContaining('Only in the routine “Morning briefing”'),
      findsOneWidget,
    );
    expect(find.textContaining(RegExp('^Only in a routine')), findsOneWidget);
    // They are not among those that count everywhere.
    expect(find.text('What Molty may do in routines'), findsOneWidget);
    expect(find.text('Nothing yet'), findsOneWidget);
    await tester.reach('Take back');
    // Nobody is there to ask.
    expect(find.text('Taken back'), findsOneWidget);
  });

  testWidgets('a permission reads as one, and says for whom', (tester) async {
    await app.pump(tester, at: page);
    expect(find.text('What Molty may always do'), findsOneWidget);
    expect(
      find.textContaining('Allowed: looking at your calendar\nLast used'),
      findsOneWidget,
    );
    expect(
      find.text(
        'This counts only for Molty, in your chats and in its routines, until '
        'you take it back. After it has read web pages or messages from others, '
        'it still asks before it sends or deletes something.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('a permission without an effect says why', (tester) async {
    final agents = app.thisPhone.agents;
    ApprovalRule rule(String tool, {PermissionGap? gap, bool there = true}) =>
        ApprovalRule(
          id: tool,
          agentId: 'default',
          toolName: tool,
          scope: 'x',
          label: 'doing $tool',
          createdAt: app.now,
          lastUsedAt: app.now,
          gap: gap,
          reachesRoutines: there,
        );
    agents.rules.value = [
      rule('contacts', there: false),
      rule('mcp_notion_search', gap: PermissionGap.toolChanged),
      rule('calendar'),
    ];
    await app.pump(tester, at: page);
    expect(
      find.textContaining('Allowed: doing contacts\nOnly in chats\nLast used'),
      findsOneWidget,
    );
    expect(
      find.textContaining(
        'because the service has changed what this tool does',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('it is turned off'), findsNothing);

    // Elsewhere, while the page is open.
    agents.all.value = [
      agent('default').copyWith(disabledToolsets: const {'personal'}),
    ];
    await tester.pumpAndSettle();
    expect(find.textContaining('it is turned off under'), findsNWidgets(2));

    // It did not count, so nothing will be asked.
    await tester.reach(find.text('Take back').last);
    expect(find.text('Taken back'), findsOneWidget);
    expect(find.text('Molty will ask again.'), findsNothing);
  });

  testWidgets('a permission that a rule for all overrules says so', (
    tester,
  ) async {
    app.thisPhone.settings['approvals.tools'] = {
      'calendar': 'ask',
      'terminal': 'deny',
    };
    await app.pump(tester, at: page);
    String told(String rule) =>
        'This doesn’t count now, because the rule for all agents says “$rule”.';
    expect(find.textContaining(told('Ask')), findsOneWidget);
    expect(find.textContaining(told('Never')), findsOneWidget);

    // Commands are forbidden, so nothing is asked.
    await tester.tap(find.text('Take back').last);
    await tester.pumpAndSettle();
    expect(find.text('Taken back'), findsOneWidget);
    expect(find.text('Molty will ask again.'), findsNothing);
  });

  testWidgets('taking back what all agents may does not promise a question', (
    tester,
  ) async {
    app.thisPhone.settings['approvals.tools'] = {'calendar': 'allow'};
    await app.pump(tester, at: page);
    expect(find.textContaining('This doesn’t count now'), findsNothing);
    await tester.reach('Take back');
    expect(
      find.text('Taken back. A rule for all agents still allows it.'),
      findsOneWidget,
    );
  });

  testWidgets('only the rules of this agent', (tester) async {
    await app.pump(tester, at: at(const [AskingSpot('phone', 'nova')]));
    expect(find.text('Calendar'), findsNothing);
    expect(find.text('Nothing yet'), findsOneWidget);
  });

  testWidgets('a rule for all agents is removed, and put back', (tester) async {
    const rules = {'web_*': 'deny', 'mcp-*': 'ask'};
    final settings = app.thisPhone.settings..['approvals.tools'] = rules;
    await app.pump(tester, at: at(const [AskingSpot('phone', 'nova')]));
    // The page says at once what they are.
    expect(find.text('web_*: Never\nConnectors: Ask'), findsOneWidget);
    await tester.reach('Rules for all agents');
    expect(find.text('Asks every time'), findsOneWidget);
    expect(find.text('Never allowed'), findsOneWidget);

    await tester.reach('Remove');
    expect(settings['approvals.tools'], {'mcp-*': 'ask'});
    expect(find.text('web_*'), findsNothing);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(settings['approvals.tools'], rules);
    expect(find.text('web_*'), findsOneWidget);
  });

  group('a rule for a set of tools', () {
    final page = at(const [AskingSpot('phone', 'default')]);
    Object? rules() => app.thisPhone.settings['approvals.tools'];

    /// For a set that opens to what it can do.
    Future<void> choose(WidgetTester tester, String set, String what) async {
      await tester.reach(set);
      await tester.tap(find.text('All of these'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(what).last);
      await tester.pumpAndSettle();
    }

    testWidgets('is made, changed and taken back', (tester) async {
      await app.pump(tester, at: page);
      await tester.reach('Rules for all agents');
      // Nobody has to know what these are.
      expect(find.text('Discovery'), findsNothing);
      await choose(tester, 'Files', 'Ask');
      expect(rules(), {'files': 'ask'});
      await app.leave(tester);
      await choose(tester, 'Web search', 'Never');
      expect(rules(), {'files': 'ask', 'web': 'deny'});
      await app.leave(tester);
      await choose(tester, 'Files', 'No rule');
      expect(rules(), {'web': 'deny'});
    });

    testWidgets('allows only after a question', (tester) async {
      await app.pump(tester, at: page);
      await tester.reach('Rules for all agents');
      await choose(tester, 'Files', 'Allow');
      expect(find.text('Allow “Files” for all agents?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(rules(), anyOf(isNull, isEmpty));
      await app.leave(tester);
      await choose(tester, 'Files', 'Allow');
      await tester.tap(find.text('Allow').last);
      await tester.pumpAndSettle();
      expect(rules(), {'files': 'allow'});
    });

    testWidgets('is not shown as made when that fails', (tester) async {
      await app.pump(tester, at: page);
      await tester.reach('Rules for all agents');
      app.thisPhone.nextTrouble = const Trouble(TroubleKind.storageFull);
      await choose(tester, 'Files', 'Never');
      expect(rules(), anyOf(isNull, isEmpty));
      final files = tester
          .widgetList<FcRow>(find.byType(FcRow))
          .firstWhere((row) => row.title == 'All of these');
      expect(files.value, 'No rule');
      expect(
        find.text('This phone has no space left. Free some, then try again.'),
        findsOneWidget,
      );
    });

    testWidgets('that nobody understands forbids, and says so', (tester) async {
      app.thisPhone.settings['approvals.tools'] = {'files': 'maybe'};
      await app.pump(tester, at: page);
      expect(find.text('Files: Never'), findsOneWidget);
    });

    testWidgets('that has no meaning forbids everything', (tester) async {
      app.thisPhone.settings['approvals.tools'] = {'read file': 'allow'};
      await app.pump(tester, at: page);
      expect(find.text('Everything: Never'), findsOneWidget);
      await tester.reach('Rules for all agents');
      expect(find.textContaining('“read file” is about'), findsOneWidget);
    });

    testWidgets('says when another one decides', (tester) async {
      app.thisPhone.agents.rules.value = const [];
      app.thisPhone.settings['approvals.tools'] = {
        'files': 'allow',
        'memory': 'ask',
        'web_search': 'deny',
        '*': 'ask',
      };
      await app.pump(tester, at: page);
      await tester.reach('Rules for all agents');
      Future<FcRow> row(String set) async {
        await tester.scrollUntilVisible(
          find.text(set),
          200,
          scrollable: find.byType(Scrollable).last,
        );
        return tester
            .widgetList<FcRow>(find.byType(FcRow))
            .firstWhere((row) => row.title == set);
      }

      expect((await row('Files')).value, 'Ask');
      // One of its tools is forbidden, the others ask.
      expect((await row('Web search')).value, 'Differs');
      expect((await row('Memory')).subtitle, isNot(contains('nother rule')));
      expect(
        (await row('Commands')).subtitle,
        endsWith('Another rule decides: Ask'),
      );
      await tester.scrollUntilVisible(
        find.text('Files'),
        -200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.reach('Files');
      expect(
        (await row('All of these')).subtitle,
        endsWith('Another rule is stricter: Ask'),
      );
    });

    testWidgets('tells all that it allows', (tester) async {
      await app.pump(tester, at: page);
      await tester.reach('Rules for all agents');
      await choose(tester, 'Web search', 'Allow');
      expect(
        find.textContaining(
          'send data to websites\n\nThey then use it without asking',
        ),
        findsOneWidget,
      );
    });
  });
}
