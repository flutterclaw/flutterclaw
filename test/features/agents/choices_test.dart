import 'package:fc_design/fc_design.dart';
import 'package:fc_phone/fc_phone.dart' show PermissionState, PhoneAbility;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/linux_home.dart';
import 'package:flutterclaw/local/this_phone.dart';

import '../../support/app_harness.dart';
import 'help.dart';

void main() {
  late TestApp app;
  setUp(() => app = TestApp()..fillWithSamples());
  AgentProfile agent(String id) =>
      app.thisPhone.agents.all.value.firstWhere((agent) => agent.id == id);

  group('model', () {
    final page = at(const [AgentModelSpot('phone', 'otto')]);

    testWidgets('the same as the others', (tester) async {
      await app.pump(tester, at: page);
      await tester.reach('Same as the others');
      expect(agent('otto').model, isNull);
      expect(app.asked, ['save otto']);
    });

    testWidgets('one of its own', (tester) async {
      await app.pump(tester, at: at(const [AgentModelSpot('phone', 'nova')]));
      await tester.reach('One of its own');
      await tester.reach(find.text('Claude Haiku 5.5').last);
      expect('${agent('nova').model}', 'anthropic/claude-haiku-5-5');
    });

    testWidgets('others take over in the order of the user', (tester) async {
      const first = ModelRef('anthropic', 'claude-sonnet-5-6');
      const second = ModelRef('openai', 'gpt-5');
      await app.pump(tester, at: page);
      await app.thisPhone.agents.save(
        agent('otto').copyWith(fallbacks: const [first, second]),
      );
      await tester.pumpAndSettle();
      await tester.reach(iconed(FcIcon.more).first);
      await tester.tap(find.text('Move down'));
      await tester.pumpAndSettle();
      expect(agent('otto').fallbacks, [second, first]);

      await tester.reach(iconed(FcIcon.more).first);
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(agent('otto').fallbacks, [first]);
      await app.leave(tester);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(agent('otto').fallbacks, [second, first]);
    });

    testWidgets('an undo changes nothing else', (tester) async {
      const first = ModelRef('anthropic', 'claude-sonnet-5-6');
      const second = ModelRef('openai', 'gpt-5');
      const third = ModelRef('anthropic', 'claude-opus-5-6');
      await app.pump(tester, at: page);
      final agents = app.thisPhone.agents;
      await agents.save(
        agent('otto').copyWith(fallbacks: const [first, second, third]),
      );
      await tester.pumpAndSettle();
      await tester.reach(iconed(FcIcon.more).at(1));
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(agent('otto').fallbacks, [first, third]);
      // Meanwhile somewhere else.
      await agents.save(agent('otto').copyWith(fallbacks: const [third]));
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(agent('otto').fallbacks, [third, second]);
    });

    testWidgets('the model it already uses is no help', (tester) async {
      await app.pump(tester, at: page);
      await tester.reach('Add a model');
      await tester.reach(find.text('Claude Haiku 5.5').last);
      expect(find.text('It already uses this model.'), findsOneWidget);
      expect(app.asked, isEmpty);
      await tester.reach('Add a model');
      await tester.reach(find.text('Claude Sonnet 5.6').last);
      expect(agent('otto').fallbacks, [
        const ModelRef('anthropic', 'claude-sonnet-5-6'),
      ]);
    });

    testWidgets('how long it works', (tester) async {
      await app.pump(tester, at: page);
      await tester.ensureVisible(find.byType(FcSlider));
      await tester.pumpAndSettle();
      await tester.tapAt(tester.getCenter(find.byType(FcSlider)));
      await tester.pumpAndSettle();
      expect(agent('otto').maxTurns, inInclusiveRange(90, 120));
      expect(find.text('Up to ${agent('otto').maxTurns} steps'), findsWidgets);
      expect(app.asked, hasLength(1));
    });
  });

  group('what it can use', () {
    final page = at(const [AbilitiesSpot('phone', 'default')]);

    testWidgets('a set is turned off and on', (tester) async {
      await app.pump(tester, at: page);
      await tester.reach('Files');
      expect(agent('default').disabledToolsets, {'files'});
      await tester.reach('Files');
      expect(agent('default').disabledToolsets, isEmpty);
    });

    testWidgets('it stays on when that fails', (tester) async {
      await app.pump(tester, at: page);
      app.thisPhone.nextTrouble = const Trouble(TroubleKind.notReady);
      await tester.reach('Files');
      expect(agent('default').disabledToolsets, isEmpty);
      expect(tester.widget<FcSwitch>(find.byType(FcSwitch).first).value, true);
    });

    testWidgets('what is missing leads there', (tester) async {
      await app.pump(tester, at: page);
      await tester.reach('Linux isn’t installed. Set it up.');
      expect(app.opened, const LinuxSpot());
    });

    testWidgets('a permission of the system', (tester) async {
      app.phone.setPermission(PhoneAbility.calendar, PermissionState.denied);
      app.thisPhone.agents.toolsOfAll = AgentTools(
        sets: const [Toolset('personal', '')],
        tools: [
          ToolView(
            descriptor: ToolDescriptor(
              name: 'calendar',
              description: '',
              parameters: const {},
              toolset: 'personal',
              risk: ToolRisk.readPrivate,
            ),
            isEnabled: true,
            isAvailable: false,
          ),
        ],
      );
      await app.pump(tester, at: page);
      await tester.reach('This phone doesn’t allow it. Open settings.');
      expect(app.outside.calls, ['system settings']);
    });

    testWidgets('a phone without Linux does not speak of it', (tester) async {
      app.linux.state.value = const LinuxUnsupported();
      await app.pump(tester, at: page);
      expect(find.text('Linux isn’t installed. Set it up.'), findsNothing);
      expect(find.text('Files'), findsOneWidget);
    });
  });

  group('when it asks', () {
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

    testWidgets('only the rules of this agent', (tester) async {
      await app.pump(tester, at: at(const [AskingSpot('phone', 'nova')]));
      expect(find.text('See your calendar'), findsNothing);
      expect(find.text('Nothing yet'), findsOneWidget);
    });
  });

  group('a new agent', () {
    const cover = Place(covers: [NewAgentCover()]);

    testWidgets('needs a name', (tester) async {
      await app.pump(tester, at: cover);
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.text('It needs a name.'), findsOneWidget);
    });

    testWidgets('is made from a type and says hello in a chat', (tester) async {
      await app.pump(tester, at: cover);
      await tester.reach('Researcher');
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.text('What is Iris for?'), findsOneWidget);
      await tester.tap(find.text('Create Iris'));
      await tester.tap(find.text('Create Iris'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(app.asked, ['create Iris']);
      final made = app.thisPhone.agents;
      expect(
        made.documents[('iris', AgentDocument.soul)],
        contains('You are Iris'),
      );
      expect(app.navigator.place.covers, isEmpty);
      expect((app.opened! as ChatSpot).chat.agentId, 'iris');
    });

    testWidgets('a name the user has typed stays', (tester) async {
      await app.pump(tester, at: cover);
      await tester.enterText(find.byType(EditableText).first, 'Kepler');
      await tester.reach('Researcher');
      await tester.reach('Teacher');
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.textContaining('You are Kepler'), findsOneWidget);

      // Another type replaces a text nobody has touched.
      await app.leave(tester);
      expect(app.navigator.place.covers, isNotEmpty);
      await tester.reach('Writer');
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.text('Finds words, and shortens yours'), findsOneWidget);
    });

    testWidgets('can be tried again after a failure', (tester) async {
      await app.pump(tester, at: cover);
      await tester.reach('Writer');
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      app.thisPhone.nextTrouble = const Trouble(TroubleKind.notReady);
      await tester.tap(find.textContaining('Create'));
      await tester.pumpAndSettle();
      expect(app.navigator.place.covers, isNotEmpty);
      expect(find.byType(FcBanner), findsOneWidget);
      // It is about this step and this attempt only.
      await app.leave(tester);
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.byType(FcBanner), findsNothing);
      await tester.tap(find.textContaining('Create'));
      await tester.pumpAndSettle();
      expect(app.navigator.place.covers, isEmpty);
    });
  });
}
