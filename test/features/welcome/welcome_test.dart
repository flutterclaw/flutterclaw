import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:fc_llm/fc_llm.dart' show ModelPrice;
import 'package:fc_phone/fc_phone.dart' show PermissionState, PhoneAbility;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart'
    show
        AnimatedOpacity,
        AppLifecycleState,
        EditableText,
        Locale,
        Navigator,
        RichText,
        ScrollPosition,
        Scrollable,
        ScrollableState,
        Size,
        SizedBox,
        ValueKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/parts/winged_orb.dart';
import 'package:flutterclaw/app/services/linux_home.dart';
import 'package:flutterclaw/app/services/notices.dart' show NoticePermission;
import 'package:flutterclaw/local/this_phone.dart';

import '../../support/app_harness.dart';

const _welcome = Place(covers: [WelcomeCover()]);

/// A phone as it comes out of the store, or as somebody left it.
TestApp _newApp({
  PhoneState state = const PhoneReady(),
  List<String> accounts = const [],
  List<AgentProfile>? agents,
  bool isWelcomed = false,
  List<FakeMachine>? others,
  bool isAndroid = true,
  DefaultModels models = const DefaultModels(
    model: ModelRef('anthropic', 'claude-sonnet-5-6'),
  ),
}) => TestApp(
  isAndroid: isAndroid,
  preferences: {'welcomed': isWelcomed},
  others: others,
  thisPhone: FakeThisPhone(
    state: state,
    models: models,
    agents: agents ?? [agentNamed('FlutterClaw', emoji: '')],
    accounts: [
      for (final account in sampleAccounts)
        accountNamed(
          account.id,
          account.name,
          isConnected: accounts.contains(account.id),
        ),
    ],
  ),
);

FakeMachine _studio({List<AgentSummary>? agents}) =>
    FakeMachine(id: 'studio', name: 'Studio Mac', agents: agents);

/// The chat that is open, if nothing lies over it.
ChatRef? _openChat(TestApp app) {
  final place = app.navigator.place;
  if (place.covers.isNotEmpty) return null;
  return switch (place.trailOf(Destination.chats).lastOrNull) {
    ChatSpot(:final chat) => chat,
    _ => null,
  };
}

/// From the page of the name to the first chat.
Future<void> _toChat(WidgetTester tester, {bool isNamed = false}) async {
  if (!isNamed) {
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
  }
  expect(find.textContaining('help you any time'), findsOneWidget);
  await tester.tap(find.text('Start chatting'));
  await tester.pumpAndSettle();
}

/// Shows what can be chosen besides the name.
Future<void> _unfold(WidgetTester tester) async {
  await tester.tap(find.text('Customize'));
  await tester.pumpAndSettle();
}

Future<void> _tapShown(WidgetTester tester, Finder found) async {
  await tester.ensureVisible(found);
  await tester.pumpAndSettle();
  await tester.tap(found);
  await tester.pumpAndSettle();
}

/// Begins in one of the rare ways.
Future<void> _begin(WidgetTester tester, String way) async {
  await _tapShown(tester, find.text('Other ways to start'));
  await _tapShown(tester, find.text(way));
}

final _report = MigrationReport(
  finishedAt: DateTime(2026, 3, 18),
  counts: const MigrationCounts(agents: 2, chats: 1),
  notices: [
    MigrationNotice(MigrationNoticeKind.secretMissing, const {
      'kind': 'provider',
      'name': 'openai',
    }),
  ],
);

void main() {
  group('on this phone', () {
    testWidgets('account, agent, first chat', (tester) async {
      final app = _newApp();
      await app.pump(tester, at: _welcome);
      await tester.tap(find.text('Get started'));
      await tester.pumpAndSettle();
      expect(app.navigator.place.covers.last, const AddAccountCover());

      await app.thisPhone.accounts.connect('openai');
      app.navigator.uncover();
      await tester.pumpAndSettle();
      expect(find.text('Name your assistant'), findsOneWidget);
      expect(app.preferences.isWelcomed.value, isFalse);

      await _toChat(tester);
      final agent = app.thisPhone.agents.all.value.single;
      expect(agent.name, 'Assistant');
      expect(agent.emoji, isEmpty);
      expect(
        app.thisPhone.agents.documents[(agent.id, AgentDocument.soul)],
        startsWith('You are Assistant, '),
      );
      expect(app.preferences.isWelcomed.value, isTrue);
      expect(_openChat(app)?.machineId, 'phone');
      expect(_openChat(app)?.isUnborn, isTrue);
    });

    testWidgets('nobody meets a lobster or a word of the trade', (
      tester,
    ) async {
      final app = _newApp();
      await app.pump(tester, at: _welcome);
      void look() {
        final said = [
          for (final text in tester.allWidgets.whereType<RichText>())
            text.text.toPlainText(),
        ].join('\n');
        expect(
          said,
          isNot(
            contains(
              RegExp(
                'molty|lobster|🦞|claw|server|gateway|token|agent',
                caseSensitive: false,
              ),
            ),
          ),
        );
        expect(tester.widget<WingedOrb>(find.byType(WingedOrb)).emoji, isNull);
      }

      look();
      await app.thisPhone.accounts.connect('openai');
      await tester.tap(find.text('Get started'));
      await tester.pumpAndSettle();
      look();
      await _unfold(tester);
      for (final character in ['Warm', 'Witty', 'Calm']) {
        await _tapShown(tester, find.text(character));
        look();
      }
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      look();
      expect(find.text('Let your assistant help you any time'), findsOne);
    });

    testWidgets('who closes the account page is asked again', (tester) async {
      final app = _newApp();
      await app.pump(tester, at: _welcome);
      await tester.tap(find.text('Get started'));
      await tester.pumpAndSettle();
      app.navigator.uncover();
      await tester.pumpAndSettle();
      expect(find.text('Your personal AI assistant'), findsOneWidget);
      await tester.tap(find.text('Get started'));
      await tester.pumpAndSettle();
      expect(app.navigator.place.covers.last, const AddAccountCover());
    });

    for (final look in [AppLooks.cupertino, AppLooks.material]) {
      testWidgets('is made with the keys alone, ${look.name}', (tester) async {
        final app = _newApp(accounts: ['anthropic']);
        await app.pump(tester, at: _welcome, look: look);
        expect(await tester.findKeyGaps(), isEmpty);
        await _unfold(tester);
        expect(find.bySemanticsLabel('Teal'), findsOne);
        expect(await tester.findKeyGaps(), isEmpty);
      });
    }

    testWidgets('name, color and character are used', (tester) async {
      final app = _newApp(accounts: ['anthropic']);
      await app.pump(tester, at: _welcome);
      await tester.enterText(find.byType(FcFieldRow), ' Ada ');
      expect(find.bySemanticsLabel('Teal'), findsNothing);
      expect(find.textContaining('I’m Ada'), findsNothing);
      await _unfold(tester);
      expect(find.textContaining('I’m Ada'), findsOneWidget);
      await _tapShown(tester, find.bySemanticsLabel('Teal'));
      await _tapShown(tester, find.text('Witty'));
      expect(find.textContaining('Ada, at your service'), findsOneWidget);
      expect(
        tester.widget<WingedOrb>(find.byType(WingedOrb)).hue,
        AgentHue.lagoon,
      );

      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      final agent = app.thisPhone.agents.all.value.single;
      expect(agent.name, 'Ada');
      expect(agent.hue, AgentHue.lagoon.index);
      final soul =
          app.thisPhone.agents.documents[(agent.id, AgentDocument.soul)];
      expect(soul, contains('dry sense of humor'));
      expect(soul, contains('You are Ada'));
    });

    testWidgets('an empty name becomes the usual one', (tester) async {
      final app = _newApp(accounts: ['anthropic']);
      await app.pump(tester, at: _welcome);
      await tester.enterText(find.byType(FcFieldRow), '  ');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(app.thisPhone.agents.all.value.single.name, 'Assistant');
    });

    for (final look in [AppLooks.glass, AppLooks.material]) {
      testWidgets('the name of an empty field is seen, ${look.name}', (
        tester,
      ) async {
        final app = _newApp(accounts: ['anthropic']);
        await app.pump(tester, at: _welcome, look: look);
        expect(find.text('Assistant'), findsOneWidget);
        final veils = tester.widgetList<AnimatedOpacity>(
          find.ancestor(
            of: find.text('Assistant'),
            matching: find.byType(AnimatedOpacity),
          ),
        );
        expect(veils.map((veil) => veil.opacity), everyElement(1));
      });
    }

    testWidgets('a name can be taken from the ideas, and given back', (
      tester,
    ) async {
      final app = _newApp(accounts: ['anthropic']);
      await app.pump(tester, at: _welcome);
      final field = find.descendant(
        of: find.byType(FcFieldRow),
        matching: find.byType(EditableText),
      );
      String written() => tester.widget<EditableText>(field).controller.text;
      expect(written(), isEmpty);
      await tester.tap(find.widgetWithText(FcChip, 'Nova'));
      await tester.pumpAndSettle();
      expect(written(), 'Nova');
      await tester.tap(find.widgetWithText(FcChip, 'Nova'));
      await tester.pumpAndSettle();
      expect(written(), isEmpty);
      await tester.tap(find.widgetWithText(FcChip, 'Luna'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(app.thisPhone.agents.all.value.single.name, 'Luna');
      expect(find.text('Let Luna help you any time'), findsOneWidget);
    });

    testWidgets('a failure keeps what was typed, and a second try works', (
      tester,
    ) async {
      final app = _newApp(accounts: ['anthropic']);
      await app.pump(tester, at: _welcome);
      await tester.enterText(find.byType(FcFieldRow), 'Ada');
      app.thisPhone.nextTrouble = const Trouble(TroubleKind.broken);
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(app.preferences.isWelcomed.value, isFalse);
      expect(find.text('Ada'), findsOneWidget);

      await _toChat(tester);
      expect(app.thisPhone.agents.all.value.single.name, 'Ada');
      expect(_openChat(app), isNotNull);
    });

    testWidgets('two taps make one agent', (tester) async {
      final app = _newApp(accounts: ['anthropic'], agents: const []);
      await app.pump(tester, at: _welcome);
      // The page takes no finger any more as soon as the agent is there.
      final button = find.ancestor(
        of: find.text('Continue'),
        matching: find.byType(FcButton),
      );
      final tap = tester.widget<FcButton>(button).onPressed!;
      tap();
      tap();
      await tester.pumpAndSettle();
      expect(app.thisPhone.agents.all.value, hasLength(1));
      expect(app.thisPhone.calls.where((c) => c.startsWith('create')), [
        'create Assistant',
      ]);
    });

    testWidgets('another account is used for the model', (tester) async {
      final app = _newApp(accounts: ['anthropic']);
      app.thisPhone.accounts.modelsBy['openai'] = const [
        ModelInfo(ref: ModelRef('openai', 'gpt-best'), contextWindow: 100000),
        ModelInfo(ref: ModelRef('openai', 'gpt-small'), contextWindow: 100000),
      ];
      await app.pump(tester, at: _welcome);
      await _unfold(tester);
      expect(find.text('Anthropic'), findsOneWidget);
      await _tapShown(tester, find.text('AI provider'));
      await tester.tap(find.text('Connect an account'));
      await tester.pumpAndSettle();
      await app.thisPhone.accounts.connect('openai');
      app.navigator.uncover();
      await tester.pumpAndSettle();
      expect(
        app.thisPhone.accounts.models.value.model,
        const ModelRef('openai', 'gpt-best'),
      );
      expect(find.text('OpenAI'), findsOneWidget);
    });

    testWidgets('of several accounts, another one is used with a tap', (
      tester,
    ) async {
      final app = _newApp(accounts: ['anthropic', 'openai']);
      final accounts = app.thisPhone.accounts;
      accounts.models.value = const DefaultModels(
        model: ModelRef('anthropic', 'claude-sonnet-5-6'),
      );
      accounts.modelsBy['openai'] = const [
        ModelInfo(ref: ModelRef('openai', 'gpt-best'), contextWindow: 100000),
      ];
      await app.pump(tester, at: _welcome);
      await _unfold(tester);
      await _tapShown(tester, find.text('AI provider'));
      await tester.tap(find.text('OpenAI'));
      await tester.pumpAndSettle();
      expect(accounts.models.value.model, const ModelRef('openai', 'gpt-best'));
      expect(app.navigator.place, _welcome);
      expect(find.text('OpenAI'), findsOneWidget);
      expect(find.text('Anthropic'), findsNothing);
    });

    testWidgets('an account without credit begins with a free model, also when '
        'it is chosen again', (tester) async {
      final app = _newApp(accounts: ['openai']);
      final accounts = app.thisPhone.accounts;
      ModelInfo glm(String id, double price) => ModelInfo(
        ref: ModelRef('openrouter', id),
        contextWindow: 100000,
        price: ModelPrice(input: price, output: price),
      );
      accounts.all.value = [
        ...accounts.all.value.where((account) => account.id != 'openrouter'),
        accountNamed(
          'openrouter',
          'OpenRouter',
          isConnected: true,
          hasCredit: false,
        ),
      ];
      accounts.models.value = const DefaultModels(
        model: ModelRef('openai', 'gpt-best'),
      );
      accounts.modelsBy['openrouter'] = [
        glm('z-ai/glm-5.3', 1),
        glm('z-ai/glm-5.3:free', 0),
      ];
      await app.pump(tester, at: _welcome);
      await _unfold(tester);
      await _tapShown(tester, find.text('AI provider'));
      await tester.tap(find.text('OpenRouter'));
      await tester.pumpAndSettle();
      expect(accounts.models.value.model?.model, 'z-ai/glm-5.3:free');
    });

    testWidgets('the page of the account shows the new model at once, and a '
        'choice made there stays', (tester) async {
      final app = _newApp(accounts: ['anthropic']);
      final accounts = app.thisPhone.accounts;
      accounts.modelsBy['openai'] = const [
        ModelInfo(ref: ModelRef('openai', 'gpt-best'), contextWindow: 100000),
        ModelInfo(ref: ModelRef('openai', 'gpt-small'), contextWindow: 100000),
      ];
      await app.pump(tester, at: _welcome);
      await _unfold(tester);
      await _tapShown(tester, find.text('AI provider'));
      await tester.tap(find.text('Connect an account'));
      await tester.pumpAndSettle();
      await accounts.connect('openai');
      await tester.pumpAndSettle();
      expect(accounts.models.value.model, const ModelRef('openai', 'gpt-best'));

      const small = ModelRef('openai', 'gpt-small');
      await accounts.setDefault(small);
      app.navigator.uncover();
      await tester.pumpAndSettle();
      expect(accounts.models.value.model, small);
    });

    testWidgets('Back while it is being saved does not end in a chat', (
      tester,
    ) async {
      final app = _newApp(accounts: ['anthropic']);
      await app.pump(tester, at: _welcome);
      final saving = Completer<void>();
      app.thisPhone.delay = saving.future;
      await tester.tap(find.text('Continue'));
      await tester.binding.handlePopRoute();
      await tester.pump();
      saving.complete();
      await tester.pumpAndSettle();
      expect(_openChat(app), isNull);
      expect(find.text('Your personal AI assistant'), findsOneWidget);
      // It has its name now, so there is nothing left to ask.
      await tester.tap(find.text('Get started'));
      await tester.pumpAndSettle();
      await _toChat(tester, isNamed: true);
      expect(_openChat(app)?.machineId, 'phone');
    });

    testWidgets('a personality that is there is not overwritten', (
      tester,
    ) async {
      final app = _newApp(accounts: ['anthropic']);
      final documents = app.thisPhone.agents.documents;
      documents[('default', AgentDocument.soul)] = 'Written by the user';
      await app.pump(tester, at: _welcome);
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(app.thisPhone.agents.all.value.single.name, 'Assistant');
      expect(documents[('default', AgentDocument.soul)], 'Written by the user');
    });

    testWidgets('one that was written before the app was closed is', (
      tester,
    ) async {
      final app = _newApp(accounts: ['anthropic']);
      await app.pump(tester, at: _welcome);
      final documents = app.thisPhone.agents.documents;
      await _unfold(tester);
      await _tapShown(tester, find.text('Witty'));
      await tester.enterText(find.byType(FcFieldRow), 'Ada');
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      final before = documents[('default', AgentDocument.soul)]!;

      await tester.pumpWidget(const SizedBox());
      final again = _newApp(accounts: ['anthropic']);
      again.thisPhone.agents.documents[('default', AgentDocument.soul)] =
          before;
      await again.pump(tester, at: _welcome);
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(
        again.thisPhone.agents.documents[('default', AgentDocument.soul)],
        allOf(startsWith('You are Assistant, '), contains('calm and precise')),
      );
    });

    testWidgets('an agent with a name of its own is not introduced again', (
      tester,
    ) async {
      final app = _newApp(
        accounts: ['anthropic'],
        // As it comes from version 1 or from a backup.
        agents: [agentNamed('Jarvis', emoji: '')],
        isWelcomed: true,
      );
      await app.pump(tester, at: _welcome);
      await tester.tap(find.text('Get started'));
      await tester.pumpAndSettle();
      expect(_openChat(app)?.agentId, 'default');
      expect(app.thisPhone.calls, isEmpty);
    });

    testWidgets(
      'a screen reader does not say the greeting after every letter',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final app = _newApp(accounts: ['anthropic']);
        await app.pump(tester, at: _welcome);
        await _unfold(tester);
        final greeting = find.bySemanticsLabel(RegExp('^“I’m'));
        expect(tester.getSemantics(greeting), isSemantics(isLiveRegion: true));
        await tester.enterText(find.byType(FcFieldRow), 'Ada');
        await tester.pumpAndSettle();
        expect(tester.getSemantics(greeting), isSemantics(isLiveRegion: false));
        semantics.dispose();
      },
    );

    testWidgets('a name has an end', (tester) async {
      final app = _newApp(accounts: ['anthropic']);
      await app.pump(tester, at: _welcome);
      await tester.enterText(find.byType(FcFieldRow), 'A' * 200);
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(app.thisPhone.agents.all.value.single.name, 'A' * 40);
    });

    testWidgets('Back leads to the question', (tester) async {
      final app = _newApp(accounts: ['anthropic']);
      await app.pump(tester, at: _welcome);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Get started'), findsOneWidget);
      expect(app.navigator.place.covers, [const WelcomeCover()]);
      // The account is still there, so nothing has to be entered again.
      await tester.tap(find.text('Get started'));
      await tester.pumpAndSettle();
      expect(find.text('Continue'), findsOneWidget);
    });

    testWidgets('closed after the agent got its name: goes on from there', (
      tester,
    ) async {
      final app = _newApp(
        accounts: ['anthropic'],
        // With the usual name, and one that has no emoji.
        agents: [agentNamed('Assistant', emoji: '').copyWith(revision: 2)],
      );
      await app.pump(tester, at: _welcome);
      expect(app.thisPhone.calls, isEmpty);
      await _toChat(tester, isNamed: true);
      expect(_openChat(app)?.machineId, 'phone');
      expect(app.preferences.isWelcomed.value, isTrue);
    });
  });

  group('any time', () {
    final allowed = find.byWidgetPredicate(
      (widget) => widget is FcRow && widget.subtitle == 'Allowed',
    );
    testWidgets('asks for what it needs, and only once', (tester) async {
      final app = _newApp(accounts: ['anthropic']);
      app.notices.permission.value = NoticePermission.notAsked;
      app.outside.isFree = false;
      await app.pump(tester, at: _welcome, look: AppLooks.material);
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(allowed, findsNothing);

      await tester.tap(find.text('Notifications'));
      await tester.pumpAndSettle();
      expect(app.notices.calls, ['ask']);
      expect(allowed, findsOneWidget);

      await tester.tap(find.text('Run in the background'));
      expect(app.outside.calls, contains('background'));
      // The user comes back from the question of Android.
      app.outside.isFree = true;
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(allowed, findsNWidgets(2));

      await tester.tap(find.text('Start chatting'));
      await tester.pumpAndSettle();
      expect(app.preferences.askedToStayOn.value, isNotNull);
    });

    testWidgets('whoever said no finds the settings of the phone', (
      tester,
    ) async {
      final app = _newApp(accounts: ['anthropic']);
      app.notices.permission.value = NoticePermission.denied;
      await app.pump(tester, at: _welcome);
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Notifications'));
      expect(app.notices.calls, ['system settings']);
    });

    testWidgets('an iPhone says when it answers', (tester) async {
      final app = _newApp(accounts: ['anthropic'], isAndroid: false);
      app.outside.isFree = null;
      await app.pump(tester, at: _welcome, look: AppLooks.glass);
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Swiping the app away'), findsOneWidget);
      expect(find.text('Run in the background'), findsNothing);
      expect(find.text('Server mode'), findsNothing);
    });

    testWidgets('nothing has to be allowed', (tester) async {
      final app = _newApp(accounts: ['anthropic']);
      app.notices.permission.value = NoticePermission.notAsked;
      app.outside.isFree = false;
      // Other apps are offered later, in the chats.
      app.phone.setPermission(PhoneAbility.screen, PermissionState.notAsked);
      await app.pump(tester, at: _welcome);
      await _toChat(tester);
      expect(app.notices.calls, isEmpty);
      expect(app.navigator.place.covers, isEmpty);
      expect(_openChat(app)?.isUnborn, isTrue);
      expect(app.preferences.isWelcomed.value, isTrue);
      expect(app.preferences.knowsServer.value, isTrue);
    });

    testWidgets('begins with its title, however far the last page was read', (
      tester,
    ) async {
      final app = _newApp(accounts: ['anthropic']);
      await app.pump(tester, at: _welcome, look: AppLooks.glassLargestText);
      await _tapShown(tester, find.text('Continue'));
      final title = find.text('Let your assistant help you any time');
      expect(tester.getTopLeft(title).dy, greaterThan(0));
      expect(
        tester.state<ScrollableState>(find.byType(Scrollable).first).position,
        isA<ScrollPosition>().having((it) => it.pixels, 'pixels', 0),
      );
    });

    testWidgets('there is no way back to the name', (tester) async {
      final app = _newApp(accounts: ['anthropic']);
      await app.pump(tester, at: _welcome);
      expect(find.bySemanticsLabel('Back'), findsOneWidget);
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Back'), findsNothing);
    });
  });

  group('on my computer', () {
    testWidgets('the first chat is with the agent of the new machine', (
      tester,
    ) async {
      final app = _newApp();
      await app.pump(tester, at: _welcome);
      await _begin(tester, 'I already have a Hermes or OpenClaw server');
      expect(app.navigator.place.covers.last, const AddMachineCover());

      app.fleet.add(_studio());
      await tester.pumpAndSettle();
      // It is still talking to the user there.
      expect(app.navigator.place.covers.last, const AddMachineCover());

      app.navigator.uncover();
      await tester.pumpAndSettle();
      expect(_openChat(app)?.machineId, 'studio');
      expect(app.preferences.isWelcomed.value, isTrue);
    });

    testWidgets('the agent that was chosen there answers, not the first one', (
      tester,
    ) async {
      final app = _newApp();
      await app.pump(tester, at: _welcome);
      await _begin(tester, 'I already have a Hermes or OpenClaw server');
      app.fleet.add(
        _studio(
          agents: const [
            AgentSummary(machineId: 'studio', id: 'default', name: 'One'),
            AgentSummary(machineId: 'studio', id: 'vera', name: 'Vera'),
          ],
        ),
      );
      await tester.pumpAndSettle();
      // What the last page of adding a machine does.
      final chosen = ChatRef.unborn(machineId: 'studio', agentId: 'vera');
      app.navigator
        ..uncover()
        ..go(Destination.chats, [ChatSpot(chosen)]);
      await tester.pumpAndSettle();
      expect(_openChat(app)?.agentId, 'vera');
    });

    testWidgets('without a choice, its default agent answers', (tester) async {
      final app = _newApp(
        others: [
          _studio(
            agents: const [
              AgentSummary(machineId: 'studio', id: 'ada', name: 'Ada'),
              AgentSummary(
                machineId: 'studio',
                id: 'vera',
                name: 'Vera',
                isDefault: true,
              ),
            ],
          ),
        ],
      );
      await app.pump(tester, at: _welcome);
      expect(_openChat(app)?.agentId, 'vera');
    });

    testWidgets('waits for the agents', (tester) async {
      final app = _newApp();
      await app.pump(tester, at: _welcome);
      await _begin(tester, 'I already have a Hermes or OpenClaw server');
      final studio = _studio(agents: const []);
      app.fleet.add(studio);
      app.navigator.uncover();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Finding the agents on Studio Mac'), findsOneWidget);
      studio.agents.all.value = const [
        AgentSummary(machineId: 'studio', id: 'vera', name: 'Vera'),
      ];
      await tester.pumpAndSettle();
      expect(_openChat(app)?.agentId, 'vera');
    });

    testWidgets('but not for ever', (tester) async {
      final app = _newApp();
      await app.pump(tester, at: _welcome);
      await _begin(tester, 'I already have a Hermes or OpenClaw server');
      app.fleet.add(_studio(agents: const []));
      app.navigator.uncover();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(app.navigator.place.covers, isEmpty);
      expect(app.preferences.isWelcomed.value, isTrue);
    });

    testWidgets('closed before the first chat: goes on with it', (
      tester,
    ) async {
      final app = _newApp(others: [_studio()]);
      await app.pump(tester, at: _welcome);
      expect(_openChat(app)?.machineId, 'studio');
    });
  });

  group('looking around', () {
    testWidgets('ends the first start without anything', (tester) async {
      final app = _newApp();
      await app.pump(tester, at: _welcome);
      await _begin(tester, 'Look around first');
      expect(app.navigator.place.covers, isEmpty);
      expect(app.preferences.isWelcomed.value, isTrue);
      expect(app.thisPhone.calls, isEmpty);
    });

    testWidgets('the sheet with the other ways can be closed again', (
      tester,
    ) async {
      final app = _newApp();
      await app.pump(tester, at: _welcome);
      expect(find.text('Look around first'), findsNothing);
      await _tapShown(tester, find.text('Other ways to start'));
      expect(find.text('Look around first'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Look around first'), findsNothing);
      expect(app.navigator.place, _welcome);
      expect(app.preferences.isWelcomed.value, isFalse);
    });

    testWidgets('leaves it to the chats to say that the phone is a server', (
      tester,
    ) async {
      final app = _newApp();
      await app.pump(tester, at: _welcome);
      await _begin(tester, 'Look around first');
      expect(app.preferences.knowsServer.value, isFalse);
      expect(find.text(shownWords.chatsNewsTitle), findsNothing);
      await app.thisPhone.accounts.connect('anthropic');
      await tester.pumpAndSettle();
      expect(find.text(shownWords.chatsNewsTitle), findsOneWidget);
    });

    testWidgets('whoever connects an account later names the assistant too', (
      tester,
    ) async {
      final app = _newApp(models: const DefaultModels());
      await app.pump(tester, at: _welcome);
      await _begin(tester, 'Look around first');
      await tester.tap(find.text(shownWords.chatsNoAccountAction));
      await tester.pumpAndSettle();
      expect(app.navigator.place.covers, const [WelcomeCover()]);
      await tester.tap(find.text('Get started'));
      await tester.pumpAndSettle();
      await app.thisPhone.accounts.connect('anthropic');
      app.navigator.uncover();
      await tester.pumpAndSettle();
      expect(find.text(shownWords.welcomeNameTitle), findsOneWidget);
    });

    testWidgets('coming back later can be taken back', (tester) async {
      final app = _newApp(isWelcomed: true);
      await app.pump(tester, at: _welcome);
      await tester.tap(find.bySemanticsLabel('Close'));
      await tester.pumpAndSettle();
      expect(app.navigator.place.covers, isEmpty);
    });

    testWidgets('on the first start, Back leaves the app', (tester) async {
      final calls = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          calls.add(call.method);
          return null;
        },
      );
      final app = _newApp();
      await app.pump(tester, at: _welcome);
      expect(find.bySemanticsLabel('Close'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(calls, contains('SystemNavigator.pop'));
      expect(app.navigator.place.covers, [const WelcomeCover()]);
    });

    testWidgets('privacy can be read before anything else', (tester) async {
      final app = _newApp();
      await app.pump(tester, at: _welcome);
      await tester.tap(find.textContaining('Chats stay on your devices'));
      await tester.pumpAndSettle();
      expect(
        app.navigator.place.covers.last,
        const SettingsCover([PrivacySpot()]),
      );
    });
  });

  group('from version 1', () {
    testWidgets('starting, moving, arrived', (tester) async {
      final app = _newApp(
        state: const PhoneStarting(),
        agents: [
          agentNamed('Jarvis'),
          agentNamed('Vera', id: 'vera'),
        ],
      );
      await app.pump(
        tester,
        at: _welcome,
        look: const FcLook(DesignLanguage.glass, reduceMotion: false),
        settle: false,
      );
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Get started'), findsNothing);
      await tester.pump(const Duration(seconds: 3));
      expect(find.textContaining('first start'), findsOneWidget);

      app.thisPhone.state.value = const PhoneMovingIn(0.5);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Moving your agents and chats'), findsOneWidget);
      expect(find.text('50%'), findsOneWidget);

      app.thisPhone.state.value = PhoneReady(movedIn: _report);
      await tester.pumpAndSettle();
      expect(find.text('2 agents'), findsOneWidget);
      expect(find.text('1 chat'), findsOneWidget);

      await tester.tap(find.text('Continue'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      // Several agents have come, so none of them is named.
      expect(find.text('Let your agents stay on'), findsOneWidget);
      await tester.tap(find.text('Start chatting'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      // The page keeps what it says until it is gone.
      expect(find.text('Start chatting'), findsOneWidget);
      expect(find.bySemanticsLabel('Close'), findsNothing);
      await tester.pumpAndSettle();
      expect(app.navigator.place, const Place());
      expect(app.preferences.isWelcomed.value, isTrue);
    });

    testWidgets('a phone that did not answer all the time can do so now', (
      tester,
    ) async {
      final app = _newApp(state: PhoneReady(movedIn: _report));
      app.thisPhone.settings['energy.mode'] = 'open';
      await app.pump(tester, at: _welcome);
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(
        find.text('Your agents answer only while the app is open.'),
        findsOneWidget,
      );
      expect(find.textContaining('any time'), findsNothing);
      expect(find.text('Let your agents stay on'), findsOneWidget);
      expect(find.text('Run in the background'), findsNothing);
      await tester.shoot('welcome/moved-in-server');

      await tester.tap(find.text('Answer all the time'));
      await tester.pumpAndSettle();
      expect(app.thisPhone.settings['energy.mode'], 'always');
      expect(
        find.text('Your agents answer only while the app is open.'),
        findsNothing,
      );
      expect(find.text('Run in the background'), findsOneWidget);
      expect(find.textContaining('help you any time'), findsOneWidget);
    });

    testWidgets('what came is in two columns if each has its line there', (
      tester,
    ) async {
      final report = MigrationReport(
        finishedAt: DateTime(2026, 3, 18),
        counts: const MigrationCounts(agents: 3, chats: 128, memories: 57),
      );
      for (final (language, first, second, hasTwo) in [
        ('en', '3 agents', '128 chats', true),
        ('de', '3 Agenten', '128 Chats', false),
      ]) {
        await tester.pumpWidget(const SizedBox());
        await _newApp(state: PhoneReady(movedIn: report)).pump(
          tester,
          at: _welcome,
          look: AppLooks.glass,
          locale: Locale(language),
        );
        expect(
          tester.getCenter(find.text(second)).dy ==
              tester.getCenter(find.text(first)).dy,
          hasTwo,
          reason: language,
        );
        expect(tester.findObstacles(target: 0), isEmpty, reason: language);
      }
    });

    testWidgets('on an iPhone it says that Linux has to be installed again', (
      tester,
    ) async {
      final report = MigrationReport(
        finishedAt: DateTime(2026, 3, 18),
        counts: const MigrationCounts(agents: 1, chats: 3),
        notices: [MigrationNotice(MigrationNoticeKind.pluginsLeftOut)],
      );
      final app = _newApp(state: PhoneReady(movedIn: report), isAndroid: false);
      app.linux.state.value = const LinuxMissing(downloadBytes: 26 << 20);
      await app.pump(tester, at: _welcome, look: AppLooks.glass, picture: true);
      final linux = find.text('Linux has to be installed again');
      expect(linux, findsOneWidget);
      expect(find.text('Plugins don’t run any more'), findsOneWidget);
      expect(find.text('Everything has arrived'), findsNothing);
      await tester.shoot('welcome/moved in on an iPhone');
      await tester.tap(linux);
      await tester.pumpAndSettle();
      expect(
        app.navigator.place.covers.last,
        const SettingsCover([LinuxSpot()]),
      );
    });

    testWidgets('a missing key can be entered there', (tester) async {
      final app = _newApp(state: PhoneReady(movedIn: _report));
      await app.pump(tester, at: _welcome);
      await tester.tap(find.text('OpenAI needs its key again'));
      await tester.pumpAndSettle();
      expect(app.navigator.place.covers.last, const AddAccountCover('openai'));
      await app.thisPhone.accounts.connect('openai');
      app.navigator.uncover();
      await tester.pumpAndSettle();
      expect(find.text('OpenAI needs its key again'), findsNothing);
      expect(find.text('Everything has arrived'), findsOneWidget);
    });
  });

  group('a backup', () {
    LocalFile file() => LocalFile(
      id: 'b',
      name: 'flutterclaw.tar.gz',
      mimeType: 'application/octet-stream',
      path: '/tmp/flutterclaw.tar.gz',
      size: 4096,
      read: (_) => const Stream.empty(),
    );

    Future<void> tap(WidgetTester tester, String text) async {
      final found = find.text(text);
      await tester.ensureVisible(found);
      await tester.pumpAndSettle();
      await tester.tap(found);
      await tester.pumpAndSettle();
    }

    testWidgets('without keys brings the chats, then asks for the account its '
        'agents use', (tester) async {
      final app = _newApp()..outside.chosen = [file()];
      app.thisPhone.accounts.models.value = const DefaultModels(
        model: ModelRef('anthropic', 'claude-sonnet-5-6'),
      );
      await app.pump(tester, at: _welcome);
      await _begin(tester, 'Restore a backup');
      await tap(tester, 'Replace everything');
      expect(find.text('Backup restored'), findsOneWidget);
      expect(app.navigator.place, _welcome, reason: 'it can still be read');
      Navigator.pop(tester.element(find.text('Backup restored')));
      await tester.pumpAndSettle();
      expect(app.services.preferences.isWelcomed.value, isTrue);
      expect(app.navigator.place.covers, const [AddAccountCover('anthropic')]);
      expect(app.navigator.place.destination, Destination.chats);
    });

    testWidgets('with keys is all there is to do', (tester) async {
      final app = _newApp()..outside.chosen = [file()];
      await app.pump(tester, at: _welcome);
      await _begin(tester, 'Restore a backup');
      await app.thisPhone.accounts.connect('anthropic');
      await tap(tester, 'Replace everything');
      Navigator.pop(tester.element(find.text('Backup restored')));
      await tester.pumpAndSettle();
      expect(app.navigator.place, const Place());
    });

    testWidgets('without a password is not asked for one', (tester) async {
      final app = _newApp()..outside.chosen = [file()];
      await app.pump(tester, at: _welcome);
      await _begin(tester, 'Restore a backup');
      expect(find.text('Password of the backup'), findsNothing);
      app.thisPhone.nextTrouble = const Trouble(TroubleKind.storageFull);
      await tap(tester, 'Replace everything');
      expect(find.textContaining('no space left'), findsOneWidget);
      expect(find.textContaining('password'), findsNothing);
      Navigator.pop(tester.element(find.text('Replace everything')));
      await tester.pumpAndSettle();
    });

    testWidgets('that does not open leaves everything as it was', (
      tester,
    ) async {
      final app = _newApp()..outside.chosen = [file()];
      app.thisPhone.storage.isBackupLocked = true;
      await app.pump(tester, at: _welcome);
      await _begin(tester, 'Restore a backup');
      // Without the password there is nothing to try.
      await tap(tester, 'Replace everything');
      expect(app.thisPhone.calls, isEmpty);
      await tester.enterText(find.byType(EditableText).last, 'wrong');
      await tester.pump();
      app.thisPhone.nextTrouble = Trouble(
        TroubleKind.rejected,
        reason: BackupLock.passwordWrong.name,
      );
      await tap(tester, 'Replace everything');
      expect(
        find.text('That password doesn’t open this backup.'),
        findsOneWidget,
      );
      Navigator.pop(tester.element(find.text('Replace everything')));
      await tester.pumpAndSettle();
      expect(app.navigator.place, _welcome);
      expect(app.services.preferences.isWelcomed.value, isFalse);
      expect(find.text('Other ways to start'), findsOneWidget);
    });

    testWidgets('goes on when its sheet is closed', (tester) async {
      final app = _newApp()..outside.chosen = [file()];
      await app.pump(tester, at: _welcome);
      await _begin(tester, 'Restore a backup');
      final gate = Completer<void>();
      app.thisPhone.delay = gate.future;
      await tap(tester, 'Replace everything');
      Navigator.pop(tester.element(find.textContaining('Restoring').last));
      await tester.pumpAndSettle();
      expect(find.textContaining('Restoring'), findsOneWidget);
      expect(find.byType(FcProgress), findsOneWidget);
      await tester.shoot('welcome/restoring');
      expect(app.navigator.place, _welcome);
      gate.complete();
      await tester.pumpAndSettle();
      expect(app.navigator.place.covers, const [AddAccountCover('anthropic')]);
    });
  });

  testWidgets('what is different now leads to its settings', (tester) async {
    final app = _newApp(
      state: PhoneReady(
        movedIn: MigrationReport(
          finishedAt: DateTime(2026, 3, 18),
          counts: const MigrationCounts(agents: 1, mcpServers: 2),
          notices: [
            MigrationNotice(MigrationNoticeKind.channelNowAsks, const {
              'channel': 'telegram',
            }),
          ],
        ),
      ),
    );
    app.thisPhone.channels.put(
      const ChannelView(
        id: 'telegram',
        name: 'Telegram',
        isConfigured: true,
        isEnabled: true,
        state: 'connected',
      ),
    );
    await app.pump(tester, at: _welcome);
    expect(find.text('2 services'), findsOneWidget);
    await tester.tap(find.text('New people on Telegram need your permission'));
    await tester.pumpAndSettle();
    expect(
      app.navigator.place.covers.last,
      const SettingsCover([ChannelSpot('telegram')]),
    );
  });

  testWidgets('the user says which messenger account is theirs', (
    tester,
  ) async {
    final report = MigrationReport(
      finishedAt: DateTime(2026, 3, 18),
      counts: const MigrationCounts(agents: 2),
      notices: const [],
    );
    final app = _newApp(state: PhoneReady(movedIn: report));
    app.thisPhone.channels
      ..settings['telegram'] = {
        'allow_from': ['7', '8'],
      }
      ..put(
        const ChannelView(
          id: 'telegram',
          name: 'Telegram',
          isConfigured: true,
          isEnabled: true,
          state: 'connected',
          names: {'7': 'Ana'},
          unclaimed: ['7', '8'],
        ),
      );
    await app.pump(tester, at: _welcome);
    // Not everything is done yet.
    expect(find.text(shownWords.welcomeMoved), findsNothing);
    await tester.tap(find.text('Which account on Telegram is yours?'));
    await tester.pumpAndSettle();
    expect(find.text('Which of these is you?'), findsOneWidget);
    await tester.shoot('welcome/who_is_you');
    await tester.tap(find.textContaining('Ana'));
    await tester.pumpAndSettle();
    expect(app.thisPhone.calls, isEmpty, reason: 'it asks once more');
    await tester.tap(find.text('This is me'));
    await tester.pumpAndSettle();
    expect(app.thisPhone.channels.settings['telegram'], {
      'allow_from': ['7', '8'],
      'owners': ['7'],
    });
    expect(find.text('Which account on Telegram is yours?'), findsNothing);
    expect(find.text(shownWords.welcomeMoved), findsOneWidget);
  });

  testWidgets('a routine that ran every day is named and opens', (
    tester,
  ) async {
    MigrationNotice notice(String id) => MigrationNotice(
      MigrationNoticeKind.routineOnItsDays,
      {'job': id, 'agent': 'default'},
    );
    final app = _newApp(
      state: PhoneReady(
        movedIn: MigrationReport(
          finishedAt: DateTime(2026, 3, 18),
          counts: const MigrationCounts(agents: 1, routines: 1),
          notices: [notice('briefing'), notice('deleted')],
        ),
      ),
    );
    app.fleet.find('phone')!.routines!.all.value = [
      const Routine(
        id: 'briefing',
        machineId: 'phone',
        agentId: 'default',
        name: 'Morning briefing',
        prompt: 'Tell me the weather',
        timing: RunByCron('30 7 * * 1-5'),
      ),
    ];
    await app.pump(tester, at: _welcome);
    expect(find.textContaining('runs only on its days now'), findsOneWidget);
    await tester.shoot('welcome/moved_routine');
    await tester.tap(find.textContaining('runs only on its days now'));
    await tester.pumpAndSettle();
    expect(app.navigator.place.destination, Destination.routines);
    expect(app.navigator.place.covers, isEmpty);
    expect(app.navigator.place.trailOf(Destination.routines), const [
      RoutineSpot('phone', 'briefing'),
    ]);
    expect(app.preferences.isWelcomed.value, isTrue);
  });

  for (final isAndroid in [true, false]) {
    testWidgets('what routines may go on to do is said on '
        '${isAndroid ? 'Android' : 'an iPhone'}', (tester) async {
      final app = _newApp(
        isAndroid: isAndroid,
        state: PhoneReady(
          movedIn: MigrationReport(
            finishedAt: DateTime(2026, 3, 18),
            counts: const MigrationCounts(agents: 1, routines: 2),
            notices: [MigrationNotice(MigrationNoticeKind.routinesMayGoOn)],
          ),
        ),
      );
      app.machine.routines!.all.value = const [
        Routine(
          id: 'briefing',
          machineId: 'phone',
          agentId: 'default',
          name: 'Morning briefing',
          timing: RunByCron('30 7 * * *'),
        ),
      ];
      await app.pump(tester, at: _welcome);
      expect(find.text(shownWords.welcomeNoteGoOn), findsOneWidget);
      expect(
        find.textContaining(shownWords.welcomeNoteGoOnAbout),
        findsOneWidget,
      );
      // No app may operate another one on an iPhone.
      expect(
        find.textContaining(shownWords.welcomeNoteGoOnApps),
        isAndroid ? findsOneWidget : findsNothing,
      );
      if (isAndroid) await tester.shoot('welcome/moved_permissions');
    });
  }

  group('broken', () {
    testWidgets('help is one tap away', (tester) async {
      final app = _newApp(state: const PhoneBroken('x'));
      await app.pump(tester, at: _welcome);
      await tester.tap(find.text('Get help'));
      await tester.pumpAndSettle();
      expect(
        app.navigator.place.covers.last,
        const SettingsCover([HelpSpot()]),
      );
    });

    testWidgets('by the old data: one can begin without it', (tester) async {
      final app = _newApp(
        state: const PhoneBroken('locked', canStartWithoutOld: true),
      );
      await app.pump(tester, at: _welcome);
      await tester.tap(find.text('Start without the old data'));
      await tester.pumpAndSettle();
      expect(app.thisPhone.calls, isEmpty);
      await tester.tap(find.text('Start'));
      await tester.pumpAndSettle();
      expect(app.thisPhone.calls, ['start without the old version']);
      expect(find.text('Get started'), findsOneWidget);
    });

    testWidgets('can be tried again', (tester) async {
      final app = _newApp(state: const PhoneBroken('disk image is malformed'));
      await app.pump(tester, at: _welcome);
      expect(find.text('disk image is malformed'), findsOneWidget);
      expect(find.text('Start without the old data'), findsNothing);
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(app.thisPhone.calls, ['restart']);
      expect(find.text('Get started'), findsOneWidget);
    });

    testWidgets('a full phone is told how to help', (tester) async {
      final app = _newApp(state: const PhoneBroken('', isStorageFull: true));
      await app.pump(tester, at: _welcome);
      expect(find.textContaining('This phone is full'), findsOneWidget);
    });

    testWidgets('a full phone is told how much it needs', (tester) async {
      final app = _newApp(
        state: const PhoneBroken(
          'Free up 331 MB and try again.',
          isStorageFull: true,
          missingBytes: 330_100_000,
          canStartWithoutOld: true,
        ),
      );
      await app.pump(tester, at: _welcome);
      expect(
        find.textContaining('Free up 331 MB, for example'),
        findsOneWidget,
      );
      // The English detail has nothing to add.
      expect(find.textContaining('331 MB'), findsOneWidget);
    });
  });

  for (final look in [AppLooks.glass, AppLooks.material]) {
    testWidgets('everybody can use it, ${look.name}', (tester) async {
      final guideline = look.language.isApple
          ? iOSTapTargetGuideline
          : androidTapTargetGuideline;
      final semantics = tester.ensureSemantics();
      for (final accounts in [
        <String>[],
        ['anthropic'],
      ]) {
        await _newApp(accounts: accounts)
            .pump(tester, at: _welcome, look: look);
        // The segments of the system are 28 high on iOS.
        if (!look.language.isApple || accounts.isEmpty) {
          await expectLater(tester, meetsGuideline(guideline));
        }
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        expect(tester.binding.hasScheduledFrame, isFalse);
      }
      semantics.dispose();
    });
  }

  for (final look in [AppLooks.glassLargeText, AppLooks.materialLargeText]) {
    testWidgets('nothing runs through the way back, ${look.name}', (
      tester,
    ) async {
      await _newApp(accounts: ['anthropic']).pump(
        tester,
        at: _welcome,
        look: look.inWindow(const Size(360, 560), look.padding),
      );
      final title = find.text('Name your assistant');
      final back = tester.getRect(find.bySemanticsLabel(shownWords.appBack));
      Future<Set<int>> colorsBeside() async {
        final stage = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(const ValueKey(#fcStage)),
        );
        return (await tester.runAsync(() async {
          final image = await stage.toImage();
          final pixels = (await image.toByteData())!;
          final line = back.center.dy.round() * image.width;
          final colors = {
            for (var x = back.right.ceil() + 4; x < image.width - 24; x++)
              pixels.getUint32((line + x) * 4),
          };
          image.dispose();
          return colors;
        }))!;
      }

      // At rest nothing lies over the light behind the orb.
      expect((await colorsBeside()).length, greaterThan(1));
      final scroll = Scrollable.of(tester.element(title)).position;
      scroll.jumpTo(tester.getRect(title).center.dy - back.center.dy);
      await tester.pumpAndSettle();
      expect(tester.getRect(title).center.dy, closeTo(back.center.dy, 1));
      expect(await colorsBeside(), hasLength(1));
    });
  }

  testWidgets('nothing falls when the window gets its size', (tester) async {
    // As Android starts an app.
    await _newApp().pump(
      tester,
      at: _welcome,
      look: const FcLook(
        DesignLanguage.material,
        reduceMotion: false,
        size: Size(393, 0),
      ),
      settle: false,
    );
    await tester.pump(const Duration(seconds: 2));
    tester.view.physicalSize = const Size(393, 852) * 2;
    await tester.pump();
    final title = find.text(shownWords.welcomeTitle);
    final first = tester.getTopLeft(title);
    // The orb breathes, and never settles.
    await tester.pump(const Duration(seconds: 2));
    expect(tester.getTopLeft(title), first);
  });

  testWidgets('with reduced motion everything is there at once', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await _newApp().pump(tester, at: _welcome, settle: false);
    await tester.pump();
    await tester.pump();
    expect(find.text('Other ways to start').hitTestable(), findsOneWidget);
  });
}
