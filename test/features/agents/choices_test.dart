import 'package:fc_design/fc_design.dart';
import 'package:fc_llm/fc_llm.dart' show ReasoningEffort;
import 'package:fc_phone/fc_phone.dart'
    show PermissionState, PhoneAbility, SwitchState;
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

  testWidgets('an empty memory has one button to fill it', (tester) async {
    await app.pump(
      tester,
      at: at(const [MemorySpot('phone', 'nova')]),
      look: AppLooks.material,
    );
    expect(find.text(shownWords.agentsRemember), findsOneWidget);
    app.navigator.place = at(const [MemorySpot('phone', 'default')]);
    await tester.pumpAndSettle();
    expect(find.text(shownWords.agentsRemember), findsOneWidget);
  });

  group('model', () {
    final page = at(const [AgentModelSpot('phone', 'otto')]);

    testWidgets('the same as the others', (tester) async {
      await app.pump(tester, at: page);
      await tester.reach(shownWords.agentsModelShared);
      expect(agent('otto').model, isNull);
      expect(app.asked, ['save otto']);
    });

    testWidgets('how varied and how long its answers are', (tester) async {
      await app.pump(tester, at: page);
      await tester.reach(shownWords.pickAdvanced);
      expect(agent('otto').temperature, isNull);
      await tester.reach(shownWords.agentsVarietySteady);
      await tester.reach(shownWords.agentsLengthMedium);
      expect(
        (agent('otto').temperature, agent('otto').maxOutputTokens),
        (0.2, 4000),
      );
      await tester.reach(shownWords.agentsLengthModel);
      expect(agent('otto').maxOutputTokens, isNull);
      await tester.shoot('agents/model_answers');
    });

    testWidgets('one of its own', (tester) async {
      await app.pump(tester, at: at(const [AgentModelSpot('phone', 'nova')]));
      await tester.reach('A model of its own');
      await tester.reach(find.text('Claude Haiku 5.5').last);
      expect('${agent('nova').model}', 'anthropic/claude-haiku-5-5');
    });

    testWidgets('the default is that of the phone, whatever others have', (
      tester,
    ) async {
      app.thisPhone.accounts.models.value = const DefaultModels(
        model: ModelRef('ollama', 'qwen3:8b'),
      );
      expect(agent('otto').model, isNotNull);
      await app.pump(tester, at: page);
      final shared = tester.widget<FcCheckRow>(
        find.widgetWithText(FcCheckRow, shownWords.agentsModelShared),
      );
      expect((shared.subtitle, shared.selected), ('qwen3:8b', false));
    });

    testWidgets('it is named before the machine has told its models', (
      tester,
    ) async {
      app.machine.models.menu.value = const ModelMenu();
      expect(agent('default').model, isNull);
      await app.pump(
        tester,
        at: at(const [AgentSpot('phone', 'default')]),
        look: const FcLook(DesignLanguage.material, size: Size(412, 1800)),
      );
      await tester.reach('Advanced');
      expect(
        find.descendant(
          of: find.widgetWithText(FcRow, 'Model'),
          matching: find.text('claude-sonnet-5-6'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('others take over in the order of the user', (tester) async {
      const first = ModelRef('anthropic', 'claude-sonnet-5-6');
      const second = ModelRef('openai', 'gpt-5');
      await app.pump(tester, at: page);
      await app.thisPhone.agents.save(
        agent('otto').copyWith(fallbacks: const [first, second]),
      );
      await tester.pumpAndSettle();
      // Quiet inside of a row, as everywhere.
      final more = tester.widgetList<FcIconButton>(
        find.byWidgetPredicate(
          (w) => w is FcIconButton && w.icon == FcIcon.more,
        ),
      );
      expect(more.map((button) => button.quiet), [isTrue, isTrue]);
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

    testWidgets('who takes over is decided for all, or for this one', (
      tester,
    ) async {
      final words = shownWords;
      final accounts = app.thisPhone.accounts;
      accounts.models.value = DefaultModels(model: accounts.models.value.model);
      await app.pump(tester, at: page);
      await tester.reach(shownWords.pickAdvanced);
      FcCheckRow row(String title) =>
          tester.widget(find.widgetWithText(FcCheckRow, title));
      expect(row(words.pickStandInAuto).selected, isTrue);
      await tester.shoot('agents/model_stand_ins');
      await tester.reach(words.pickStandInNever);
      expect(agent('otto').fallbacks, isEmpty);
      expect(row(words.pickStandInNever).selected, isTrue);
      await tester.reach(words.pickStandInAuto);
      expect(agent('otto').fallbacks, isNull);

      // What applies to all agents is told, whatever it is.
      accounts.models.value = DefaultModels(
        model: accounts.models.value.model,
        fallbacks: const [],
      );
      await tester.pumpAndSettle();
      expect(
        row(words.agentsFallbacksShared).subtitle,
        words.agentsFallbacksSharedNever,
      );
    });

    testWidgets('the model it already uses is no help', (tester) async {
      await app.pump(tester, at: page);
      await tester.reach(shownWords.pickAdvanced);
      await tester.reach(shownWords.pickStandInList);
      await tester.reach(find.text('Claude Haiku 5.5').last);
      expect(find.text('It already uses this model.'), findsOneWidget);
      expect(app.asked, isEmpty);
      await tester.reach(shownWords.pickStandInList);
      await tester.reach(find.text('Claude Sonnet 5.6').last);
      expect(agent('otto').fallbacks, [
        const ModelRef('anthropic', 'claude-sonnet-5-6'),
      ]);
    });

    testWidgets('an effort the model does not know is the next lower one', (
      tester,
    ) async {
      await app.pump(tester, at: page);
      // The default model was another one when this was chosen.
      await app.thisPhone.agents.save(
        agent('otto').copyWith(model: null, effort: ReasoningEffort.max),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.widgetWithText(FcRow, shownWords.pickEffort),
          matching: find.text('High'),
        ),
        findsOneWidget,
      );
      // What each of them means is said where one chooses.
      await tester.reach(shownWords.pickEffort);
      expect(find.text(shownWords.agentsEffortLowMore), findsOneWidget);
      await tester.tap(find.text(shownWords.agentsEffortAuto).last);
      await tester.pumpAndSettle();
      expect(agent('otto').effort, isNull);
    });

    testWidgets('one that takes over and cannot shows itself', (tester) async {
      await app.pump(tester, at: page);
      expect(find.text(shownWords.agentsFallbacks), findsNothing);
      await app.thisPhone.agents.save(
        agent('otto')
            .copyWith(fallbacks: const [ModelRef('mistral', 'mistral-large')]),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining(
          shownWords.agentsFallbackGone('mistral-large'),
          findRichText: true,
        ),
        findsOneWidget,
      );
      expect(find.text(shownWords.agentsFallbacks), findsOneWidget);
    });

    testWidgets('how long it works', (tester) async {
      await app.pump(tester, at: page);
      await tester.reach(shownWords.pickAdvanced);
      await tester.ensureVisible(find.byType(FcSlider));
      await tester.pumpAndSettle();
      await tester.tapAt(tester.getCenter(find.byType(FcSlider)));
      await tester.pumpAndSettle();
      expect(agent('otto').maxTurns, inInclusiveRange(140, 170));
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

    testWidgets('other apps, until the phone lets it', (tester) async {
      app.phone.setPermission(PhoneAbility.screen, PermissionState.notAsked);
      app.phone.switches[PhoneAbility.screen] = SwitchState.off;
      app.thisPhone.agents.toolsOfAll = const AgentTools(
        sets: [Toolset('screen', '')],
        tools: [
          ToolView(
            descriptor: ToolDescriptor(
              name: 'screen',
              description: '',
              parameters: {},
              toolset: 'screen',
              risk: ToolRisk.control,
            ),
            isEnabled: true,
            isAvailable: true,
          ),
        ],
      );
      await app.pump(tester, at: page);
      expect(find.byType(FcSwitch), findsNothing);
      await tester.reach('Use other apps');
      expect(app.opened, const OtherAppsSpot());
    });

    testWidgets('a permission of the system', (tester) async {
      app.phone.setPermission(PhoneAbility.calendar, PermissionState.denied);
      app.thisPhone.agents.toolsOfAll = const AgentTools(
        sets: [Toolset('personal', '')],
        tools: [
          ToolView(
            descriptor: ToolDescriptor(
              name: 'calendar',
              description: '',
              parameters: {},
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

    const files = AgentTools(
      sets: [Toolset('files', '')],
      tools: [
        ToolView(
          descriptor: ToolDescriptor(
            name: 'read_file',
            description: '',
            parameters: {},
            toolset: 'files',
            risk: ToolRisk.read,
          ),
          isEnabled: true,
          isAvailable: true,
        ),
      ],
    );

    testWidgets('what a rule forbids leads to the rules', (tester) async {
      app.thisPhone.settings['approvals.tools'] = {'read_file': 'deny'};
      app.thisPhone.agents.toolsOfAll = files;
      await app.pump(tester, at: page);
      // A switch that is on would be a lie.
      expect(find.byType(FcSwitch), findsNothing);
      await tester.reach('A rule for all agents forbids it. See the rules.');
      expect(app.opened, const AskingSpot('phone', 'default'));
    });

    testWidgets('messages say that a messenger is missing, although files go', (
      tester,
    ) async {
      app.thisPhone.agents.toolsOfAll = const AgentTools(
        sets: [Toolset('messaging', '')],
        tools: [
          ToolView(
            descriptor: ToolDescriptor(
              name: 'send_message',
              description: '',
              parameters: {},
              toolset: 'messaging',
              risk: ToolRisk.outbound,
            ),
            isEnabled: true,
            isAvailable: true,
            unavailableReason: 'No messaging channel is set up.',
          ),
        ],
      );
      await app.pump(tester, at: page);
      expect(find.byType(FcSwitch), findsOneWidget);
      expect(find.textContaining('messenger'), findsWidgets);
    });

    testWidgets('what was only switched off is not called forbidden', (
      tester,
    ) async {
      app.thisPhone.settings['approvals.tools'] = {'pdf': 'deny'};
      app.thisPhone.agents
        ..all.value = [
          agent('default').copyWith(disabledToolsets: {'files'}),
        ]
        ..toolsOfAll = files;
      await app.pump(tester, at: page);
      await tester.tap(find.text('Files'));
      for (var frame = 0; frame < 20; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(find.textContaining('A rule for all agents'), findsNothing);
      }
      expect(agent('default').disabledToolsets, isEmpty);
    });

    testWidgets('it does not claim to ask when it never does', (tester) async {
      const asks =
          'Molty still asks before it looks at anything personal, unless you '
          'always allow it.';
      await app.pump(tester, at: page);
      await tester.scrollUntilVisible(find.text(asks), 200);
      app.thisPhone.agents.all.value = [
        agent('default').copyWith(approvalMode: ApprovalMode.off),
      ];
      await tester.pumpAndSettle();
      expect(find.text(asks), findsNothing);
    });

    testWidgets('a phone without Linux does not speak of it', (tester) async {
      app.linux.state.value = const LinuxUnsupported();
      await app.pump(tester, at: page);
      expect(find.text('Linux isn’t installed. Set it up.'), findsNothing);
      expect(find.text('Files'), findsOneWidget);
    });
  });

  testWidgets('a group of tools opens to a rule for each', (tester) async {
    await app.pump(tester, at: at(const [AskingSpot('phone', 'default')]));
    await tester.reach('Rules for all agents');
    await tester.reach('Web search');
    expect(find.text('All of these'), findsOneWidget);
    await tester.reach('Read web pages');
    await tester.tap(find.text('Never').last);
    await tester.pumpAndSettle();
    expect(app.thisPhone.settings['approvals.tools'], {'web_extract': 'deny'});
    await app.leave(tester);
    expect(find.text('Differs'), findsOneWidget);
    expect(find.text('Other rules'), findsNothing);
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
      await tester.reach('Research');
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
      await tester.reach('Research');
      await tester.reach('Learning');
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.textContaining('You are Kepler'), findsOneWidget);

      // Another type replaces a text nobody has touched.
      await app.leave(tester);
      expect(app.navigator.place.covers, isNotEmpty);
      await tester.reach('Writing');
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(
        find.text('Writes for you, and makes your texts shorter'),
        findsOneWidget,
      );
    });

    testWidgets('can be tried again after a failure', (tester) async {
      await app.pump(tester, at: cover);
      await tester.reach('Writing');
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
