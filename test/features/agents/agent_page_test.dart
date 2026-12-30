import 'package:fc_design/fc_design.dart';
import 'package:fc_llm/fc_llm.dart' show LlmException, LlmFailure;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/linux_home.dart';
import 'package:flutterclaw/features/agents/agent_page.dart';
import 'package:flutterclaw/features/agents/parts/face.dart';
import 'package:flutterclaw/local/this_phone.dart';

import '../../support/app_harness.dart';
import 'help.dart';

void main() {
  late TestApp app;
  setUp(() => app = TestApp()..fillWithSamples());

  group('the list', () {
    const list = Place(destination: Destination.agents);

    testWidgets('has the agents of every machine', (tester) async {
      await app.pump(tester, at: list);
      expect(find.text('Molty'), findsOneWidget);
      await tester.reach('Vera');
      expect(app.opened, const AgentSpot('studio', 'default'));
    });

    testWidgets('leads to a new agent and to a new machine', (tester) async {
      await app.pump(tester, at: list);
      await tester.tap(find.text('New agent'));
      await tester.pumpAndSettle();
      expect(app.navigator.place.covers, const [NewAgentCover()]);
    });

    testWidgets('leaves the settings to the side where they are listed there', (
      tester,
    ) async {
      await app.pump(tester, at: list, look: AppLooks.tablet);
      expect(iconed(FcIcon.settings), findsOneWidget);
      expect(iconed(FcIcon.profile), findsNothing);
      expect(iconed(FcIcon.search), findsOneWidget);
    });

    testWidgets('has the one floating button of a tablet at the side', (
      tester,
    ) async {
      await app.pump(tester, look: AppLooks.tablet);
      // Above the places of the app, and not on the page of an agent beside it.
      final side = tester.getTopRight(find.text('Routines')).dx;
      bool isAtSide(String label) => [
        for (final found in find.text(label).hitTestable().evaluate())
          (found.renderObject! as RenderBox).localToGlobal(Offset.zero).dx,
      ].any((start) => start < side);
      expect(isAtSide('New chat'), isTrue);
      app.navigator.place = list;
      await tester.pumpAndSettle();
      expect(isAtSide('New chat'), isFalse);
      expect(isAtSide('New agent'), isTrue);
      await tester.tap(find.text('New agent'));
      await tester.pumpAndSettle();
      expect(app.navigator.place.covers, const [NewAgentCover()]);
    });

    testWidgets('shows a new name at once', (tester) async {
      await app.pump(tester, at: list);
      await app.thisPhone.agents.save(
        app.thisPhone.agents.all.value.first.copyWith(name: 'Shelly'),
      );
      app.machine.agents.all.value = [
        for (final agent in app.machine.agents.all.value)
          agent.id == 'default' ? _named(agent, 'Shelly') : agent,
      ];
      await tester.pumpAndSettle();
      expect(find.text('Shelly'), findsOneWidget);
      expect(find.text('Molty'), findsNothing);
    });
  });

  testWidgets('a new agent is asked for its model last', (tester) async {
    await app.pump(
      tester,
      at: const Place(covers: [NewAgentCover()]),
      look: const FcLook(DesignLanguage.material, size: Size(412, 1800)),
    );
    await tester.reach(shownWords.agentsTypeResearcher);
    await tester.reach(shownWords.agentsNext);
    expect(
      tester.getTopLeft(find.widgetWithText(FcRow, 'Model')).dy,
      greaterThan(tester.getTopLeft(find.text('Personality')).dy),
    );
  });

  group('before the phone has started', () {
    final page = at(const [AgentSpot('phone', 'default')]);
    late List<AgentProfile> known;
    setUp(() {
      known = app.thisPhone.agents.all.value;
      app.thisPhone.agents.all.value = const [];
      app.thisPhone.state.value = const PhoneStarting();
    });

    for (final (page, later) in [
      (page, 'New chat'),
      (at(const [AbilitiesSpot('phone', 'default')]), 'Files'),
    ]) {
      testWidgets('nothing false is said where it says $later', (tester) async {
        await app.pump(tester, at: page);
        expect(find.byType(FcSkeleton), findsOneWidget);
        expect(find.textContaining('It lives on'), findsNothing);
        expect(find.textContaining('isn’t here any more'), findsNothing);

        app.thisPhone.agents.all.value = known;
        app.thisPhone.state.value = const PhoneReady();
        await tester.pumpAndSettle();
        expect(find.byType(FcSkeleton), findsNothing);
        expect(find.text(later), findsOneWidget);
      });
    }

    testWidgets('there is a way out when it cannot start', (tester) async {
      app.thisPhone.state.value = const PhoneBroken('No key');
      await app.pump(tester, at: page);
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(app.asked, contains('restart'));
      // Now it is known who is there, and this one is not.
      expect(find.text('This agent isn’t here any more'), findsOneWidget);
    });
  });

  group('the portrait', () {
    final page = at(const [AgentSpot('phone', 'nova')]);

    testWidgets('begins a chat', (tester) async {
      await app.pump(tester, at: page);
      await tester.tap(find.text('New chat'));
      await tester.pumpAndSettle();
      final spot = app.opened;
      expect(spot, isA<ChatSpot>());
      expect((spot! as ChatSpot).chat.agentId, 'nova');
    });

    testWidgets('changes name and color in one sheet', (tester) async {
      await app.pump(tester, at: page);
      await tester.tap(iconed(FcIcon.edit));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText).first, '');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(app.asked, isEmpty, reason: 'it needs a name');
      expect(find.byType(FacePreview), findsOneWidget);

      await tester.enterText(find.byType(EditableText).first, ' Stella ');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(app.asked, ['save nova']);
      expect(app.thisPhone.agents.all.value[1].name, 'Stella');
      expect(find.byType(FacePreview), findsNothing);
    });

    testWidgets('says in the sheet why saving failed', (tester) async {
      await app.pump(tester, at: page);
      await tester.tap(iconed(FcIcon.edit));
      await tester.pumpAndSettle();
      app.thisPhone.nextTrouble = const Trouble(TroubleKind.timeout);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.byType(FcBanner), findsOneWidget);
      // Nothing covers the button.
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(app.asked, ['save nova', 'save nova']);
      expect(find.byType(FacePreview), findsNothing);
    });

    testWidgets('leads to the missing name on a small phone', (tester) async {
      await app.pump(tester, at: page, look: AppLooks.smallest);
      await tester.tap(iconed(FcIcon.edit));
      await tester.pumpAndSettle();
      final name = find.byType(EditableText).first;
      await tester.enterText(name, '');
      FocusManager.instance.primaryFocus!.unfocus();
      await tester.pumpAndSettle();
      await tester.reach('Save');
      expect(app.asked, isEmpty);
      expect(tester.widget<EditableText>(name).focusNode.hasFocus, isTrue);
      expect(name.hitTestable(), findsOneWidget);
      expect(find.text('It needs a name.').hitTestable(), findsOneWidget);
    });

    testWidgets('makes it the default one, and copies it', (tester) async {
      await app.pump(tester, at: page);
      await tester.tap(iconed(FcIcon.more));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Make default agent'));
      await tester.pumpAndSettle();
      expect(app.asked, ['save nova']);
      expect(app.thisPhone.agents.all.value.first.name, 'Nova');

      await tester.tap(iconed(FcIcon.more));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Duplicate'));
      await tester.pumpAndSettle();
      expect(app.asked.last, startsWith('create '));
    });

    testWidgets('deletes after a question, and takes it back', (tester) async {
      await app.pump(tester, at: page);
      await tester.tap(iconed(FcIcon.more));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(app.asked, isEmpty);
      await tester.tap(find.text('Delete').last);
      await tester.pumpAndSettle();
      expect(app.asked, ['delete nova']);
      expect(find.byType(AgentPage), findsNothing);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(app.asked.last, 'restore agent-Nova-1');
      expect(app.thisPhone.agents.all.value, hasLength(3));
    });

    testWidgets('says that its files in Linux do not come back', (
      tester,
    ) async {
      const gone =
          'What it keeps only in Linux is deleted at once and can’t be restored.';
      Future<String> message() async {
        await tester.tap(iconed(FcIcon.more));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Delete'));
        await tester.pumpAndSettle();
        final text = tester
            .widget<WholeWords>(
              find.ancestor(
                of: find.textContaining('You can restore it'),
                matching: find.byType(WholeWords),
              ),
            )
            .text;
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        return text;
      }

      await app.pump(tester, at: page);
      for (final state in const [
        LinuxReady(version: 'Alpine 3.25'),
        LinuxBroken('proot: execve failed'),
        LinuxInstalling(0.4),
      ]) {
        app.linux.state.value = state;
        await tester.pumpAndSettle();
        expect(await message(), endsWith('for 30 days.\n\n$gone'));
      }
      for (final state in const [
        LinuxMissing(downloadBytes: 4 << 20),
        LinuxUnsupported(),
      ]) {
        app.linux.state.value = state;
        await tester.pumpAndSettle();
        expect(await message(), endsWith('for 30 days.'));
      }
      expect(app.asked, isEmpty);
    });

    testWidgets('the default one is that again when it comes back', (
      tester,
    ) async {
      await app.pump(tester, at: at(const [AgentSpot('phone', 'default')]));
      await tester.tap(iconed(FcIcon.more));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      final heir = app.thisPhone.agents.all.value[1].name;
      expect(find.textContaining(heir), findsWidgets);
      await tester.tap(find.text('Delete').last);
      await tester.pumpAndSettle();
      expect(app.asked, ['delete default']);
      expect(app.thisPhone.agents.all.value.first.name, heir);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(app.asked.skip(1), ['restore agent-Molty-1', 'save default']);
      expect(app.thisPhone.agents.all.value.first.name, 'Molty');
    });

    testWidgets('stays when it cannot be deleted', (tester) async {
      await app.pump(tester, at: page);
      app.thisPhone.nextTrouble = const Trouble(TroubleKind.broken);
      await tester.tap(iconed(FcIcon.more));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete').last);
      await tester.pumpAndSettle();
      expect(find.byType(AgentPage), findsOneWidget);
      expect(find.text('Undo'), findsNothing);
      expect(find.text('Something went wrong.'), findsOneWidget);
    });

    testWidgets('the last agent stays', (tester) async {
      final app = TestApp();
      await app.pump(tester, at: at(const [AgentSpot('phone', 'default')]));
      await tester.tap(iconed(FcIcon.more));
      await tester.pumpAndSettle();
      expect(find.text('Duplicate'), findsOneWidget);
      expect(find.text('Delete'), findsNothing);
    });

    testWidgets('what it can use leaves out what a rule forbids, and what this '
        'phone cannot have', (tester) async {
      await app.pump(tester, at: at(const [AgentSpot('phone', 'default')]));
      await tester.reach('Advanced');
      await tester.scrollUntilVisible(
        find.text('What it can use'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text('Everything'), findsOneWidget);
      // A part of a set still leaves something to use.
      await app.thisPhone.settings.set('approvals.tools', {
        'camera': 'deny',
        'read_file': 'deny',
        'web': 'ask',
      });
      await tester.pumpAndSettle();
      expect(find.text('9 of 10'), findsOneWidget);
      app.linux.state.value = const LinuxUnsupported();
      await tester.pumpAndSettle();
      expect(find.text('8 of 9'), findsOneWidget);
    });

    testWidgets('its routines begin with what failed and what comes next', (
      tester,
    ) async {
      Routine routine(
        String name, {
        int? hours,
        bool isEnabled = true,
        RoutineResult? result,
      }) => Routine(
        machineId: 'phone',
        agentId: 'default',
        id: name,
        name: name,
        timing: const RunByHand(),
        isEnabled: isEnabled,
        nextRunAt: hours == null ? null : app.now.add(Duration(hours: hours)),
        lastResult: result,
      );
      app.machine.routines!.all.value = [
        routine('Resting', hours: 1, isEnabled: false),
        routine('Later', hours: 9),
        routine('Soon', hours: 2),
        routine('Broken', hours: 20, result: RoutineResult.failed),
      ];
      await app.pump(tester, at: at(const [AgentSpot('phone', 'default')]));
      await tester.scrollUntilVisible(
        find.text('Resting'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      double top(String name) => tester.getTopLeft(find.text(name)).dy;
      final tops = [
        for (final name in ['Broken', 'Soon', 'Later', 'Resting']) top(name),
      ];
      expect(tops, [...tops]..sort());
    });

    testWidgets('the rows follow what happens on their pages', (tester) async {
      await app.pump(tester, at: at(const [AgentSpot('phone', 'default')]));
      await tester.scrollUntilVisible(
        find.text('Memory'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      app.thisPhone.agents.remembered[('default', AgentDocument.user)] = [];
      app.thisPhone.agents.changes.add('default');
      await tester.pumpAndSettle();
      expect(find.text('2 things'), findsOneWidget);
    });

    testWidgets('an agent that is gone says so', (tester) async {
      await app.pump(tester, at: page);
      app.machine.agents.all.value = [app.machine.agents.all.value.first];
      app.thisPhone.agents.all.value = [app.thisPhone.agents.all.value.first];
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('This agent isn’t here any more'), findsOneWidget);
    });

    testWidgets('of another machine shows what that tells', (tester) async {
      await app.pump(tester, at: at(const [AgentSpot('studio', 'default')]));
      expect(find.text('Vera'), findsWidgets);
      expect(find.text('Personality'), findsNothing);
      expect(iconed(FcIcon.edit), findsNothing);
    });
  });

  group('what few people change', () {
    final page = at(const [AgentSpot('phone', 'default')]);
    const tall = FcLook(DesignLanguage.material, size: Size(412, 1800));
    const folded = ['Files', 'Model', 'What it can use', 'When it asks'];

    void refuseKey() => app.thisPhone.accounts.all.value = [
      accountNamed(
        'anthropic',
        'Anthropic',
        isConnected: true,
        keyEnd: '3fA9',
        problem: const LlmException(LlmFailure.auth, 'invalid x-api-key'),
      ),
    ];

    void expectRows(Matcher matcher) {
      for (final title in folded) {
        expect(find.widgetWithText(FcRow, title), matcher);
      }
    }

    FcRow row(WidgetTester tester, String title) =>
        tester.widget<FcRow>(find.widgetWithText(FcRow, title));

    testWidgets('is folded, below who the agent is', (tester) async {
      await app.pump(tester, at: page, look: tall);
      expectRows(findsNothing);
      for (final title in ['Personality', 'Memory', 'Skills']) {
        expect(find.widgetWithText(FcRow, title), findsOneWidget);
      }
      expect(
        row(tester, 'Advanced').subtitle,
        'Files, model and what it may do',
      );
      expect(
        tester.getTopLeft(find.text('Advanced')).dy,
        greaterThan(tester.getTopLeft(find.text('Skills')).dy),
      );
    });

    testWidgets('opens, leads to its pages and stays open', (tester) async {
      await app.pump(tester, at: page, look: tall);
      await tester.reach('Advanced');
      expectRows(findsOneWidget);
      expect(row(tester, 'Advanced').subtitle, isNull);
      await tester.reach('Model');
      expect(app.opened, const AgentModelSpot('phone', 'default'));
      await app.leave(tester);
      expectRows(findsOneWidget);

      await tester.reach('Advanced');
      expectRows(findsNothing);
    });

    testWidgets('comes into sight on a small screen', (tester) async {
      await app.pump(tester, at: page, look: AppLooks.smallest);
      // From the lower edge, where nothing of it would be seen.
      await tester.scrollUntilVisible(
        find.text('Advanced'),
        100,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      final before = tester.getTopLeft(find.text('Advanced')).dy;
      await tester.tap(find.text('Advanced'));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text('Advanced')).dy, lessThan(before));
      expect(find.text('Files').hitTestable(), findsOneWidget);
    });

    testWidgets('is open while its model cannot answer, and says why', (
      tester,
    ) async {
      refuseKey();
      await app.pump(tester, at: page, look: tall);
      expectRows(findsOneWidget);
      expect(row(tester, 'Model').subtitle, 'Key not accepted');
      expect(row(tester, 'Model').subtitleTone, FcTone.needsYou);

      // Folded by hand, it stays folded and still says it.
      await tester.reach('Advanced');
      expectRows(findsNothing);
      expect(row(tester, 'Advanced').subtitle, contains('Key not accepted'));
      expect(row(tester, 'Advanced').subtitleTone, FcTone.needsYou);
    });

    testWidgets('opens when the account of its own model is not connected', (
      tester,
    ) async {
      app.thisPhone.agents.all.value = [
        app.thisPhone.agents.all.value.first.copyWith(
          model: const ModelRef('openai', 'gpt-5'),
        ),
      ];
      await app.pump(tester, at: page, look: tall);
      expect(row(tester, 'Model').subtitle, 'Not connected');
    });

    testWidgets('stays as it was on the way back in a wide window', (
      tester,
    ) async {
      await app.pump(tester, at: page, look: AppLooks.iPad);
      await tester.reach('Advanced');
      await tester.reach('When it asks');
      await app.leave(tester);
      expect(find.widgetWithText(FcRow, 'When it asks'), findsOneWidget);
    });

    testWidgets('stays open once its problem is mended', (tester) async {
      refuseKey();
      await app.pump(tester, at: page, look: tall);
      app.thisPhone.accounts.all.value = sampleAccounts;
      await tester.pumpAndSettle();
      expectRows(findsOneWidget);
      expect(row(tester, 'Model').subtitle, isNull);
    });
  });
}

AgentSummary _named(AgentSummary agent, String name) => AgentSummary(
  machineId: agent.machineId,
  id: agent.id,
  name: name,
  emoji: agent.emoji,
  description: agent.description,
  isDefault: agent.isDefault,
);
