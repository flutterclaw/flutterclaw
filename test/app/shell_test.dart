import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/accounts/accounts_page.dart';
import 'package:flutterclaw/features/agents/agent_page.dart';
import 'package:flutterclaw/features/agents/agents_page.dart';
import 'package:flutterclaw/features/chats/chats_page.dart';
import 'package:flutterclaw/features/chats/new_chat_bar.dart';
import 'package:flutterclaw/features/settings/about_page.dart';
import 'package:flutterclaw/features/settings/settings_page.dart';
import 'package:flutterclaw/local/this_phone.dart';

import '../support/app_harness.dart';

void main() {
  for (final look in [AppLooks.glass, AppLooks.materialDark, AppLooks.tablet]) {
    testWidgets('the destinations, ${look.name}', (tester) async {
      final app = TestApp();
      await app.pump(tester, look: look, picture: true);
      expect(tester.takeException(), isNull);
      await tester.shoot('shell/${look.name}');
    });
  }

  testWidgets('a destination is built when it is visited', (tester) async {
    final app = TestApp();
    await app.pump(tester, look: AppLooks.material);
    expect(find.byType(AgentsPage, skipOffstage: false), findsNothing);
    await tester.tap(find.text('Agents'));
    await tester.pumpAndSettle();
    expect(app.navigator.place.destination, Destination.agents);
    expect(find.byType(AgentsPage), findsOneWidget);
    expect(find.byType(ChatsPage, skipOffstage: false), findsOneWidget);
  });

  testWidgets('the chats count what waits', (tester) async {
    final app = TestApp();
    await app.pump(tester, look: AppLooks.material);
    app.machine.addAsk(
      const ApprovalAsk(
        id: 'a1',
        chat: ChatRef(
          machineId: 'phone',
          agentId: 'main',
          chatId: 'phone-chat-1',
        ),
        action: 'rm -rf build',
      ),
    );
    await tester.pumpAndSettle();
    // On the tab, and on the button of the inbox.
    expect(find.text('1'), findsNWidgets(2));
    expect(find.semantics.byLabel('Chats, 1 needs you'), findsOne);
  });

  testWidgets('the messengers count what the owner has to mend', (
    tester,
  ) async {
    final app = TestApp();
    await app.pump(tester, look: AppLooks.material);
    app.thisPhone.channels.put(
      const ChannelView(
        id: 'telegram',
        name: 'Telegram',
        isConfigured: true,
        isEnabled: true,
        state: 'needs_attention',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.semantics.byLabel('Connect, 1 problem'), findsOne);
  });

  testWidgets('a service that wants a new sign-in counts as well', (
    tester,
  ) async {
    final app = TestApp();
    await app.pump(tester, look: AppLooks.material);
    final notion = Connector.find('notion')!.server;
    app.thisPhone.services.all.value = [
      notion.copyWith(
        state: McpConnectionState.needsLogin,
        signIn: McpSignIn.ended,
      ),
    ];
    await tester.pumpAndSettle();
    expect(find.semantics.byLabel('Connect, 1 problem'), findsOne);
  });

  testWidgets('settings cover everything and have pages', (tester) async {
    final app = TestApp();
    await app.pump(
      tester,
      look: AppLooks.material,
      at: const Place(
        covers: [
          SettingsCover([AboutSpot()]),
        ],
      ),
    );
    expect(find.byType(AboutPage), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(app.navigator.place.covers, [const SettingsCover()]);
    expect(find.byType(SettingsPage), findsOneWidget);
  });

  testWidgets('a page behind a cover takes a window that grows', (
    tester,
  ) async {
    final app = TestApp();
    await app.pump(tester, look: AppLooks.material);
    app.navigator.cover(const SearchCover());
    await tester.pumpAndSettle();
    // A tablet is turned, a foldable opened, a window dragged wider.
    tester.view.physicalSize =
        const Size(1280, 800) * tester.view.devicePixelRatio;
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    app.navigator.uncover();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(FcPanes).first).height, 800);
  });

  testWidgets('the panes change sides with the language, also behind a menu', (
    tester,
  ) async {
    final app = TestApp(isAndroid: false)..fillWithSamples();
    await app.pump(
      tester,
      look: AppLooks.all.firstWhere((look) => look.name == 'glass_light_1210'),
    );
    app.navigator.go(Destination.chats, [
      ChatSpot(app.machine.allChats.first.ref),
    ]);
    await tester.pumpAndSettle();
    double listWidth() =>
        tester.getSize(find.textContaining('Dentist on Friday').first).width;
    final before = listWidth();
    unawaited(
      showFcActions(
        tester.element(find.byType(FcPage).last),
        actions: [FcAction(label: 'Rename', onSelected: () {})],
      ),
    );
    await tester.pumpAndSettle();
    app.preferences.language.value = const Locale('ar');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // The time beside it is as wide as the language makes it.
    expect(listWidth(), closeTo(before, 20));
  });

  testWidgets('a screen reader follows into the settings', (tester) async {
    final semantics = tester.ensureSemantics();
    final app = TestApp()..fillWithSamples();
    await app.pump(
      tester,
      look: AppLooks.all.firstWhere(
        (look) => look.name == 'material_light_200',
      ),
    );
    FakeChat chat(String id) => app.fleet.machines.value
        .expand((machine) => machine.allChats)
        .firstWhere((chat) => chat.ref.chatId == id);
    app.navigator.go(Destination.chats, [ChatSpot(chat('dinner').ref)]);
    await tester.pumpAndSettle();
    [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ].forEach(tester.binding.handleAppLifecycleStateChanged);
    await tester.pumpAndSettle();
    unawaited(tester.binding.handlePopRoute());
    await tester.pumpAndSettle();
    final gone = chat('lisbon')
      ..show(const Timeline(state: TimelineState.gone));
    gone.machine
      ..allChats.remove(gone)
      ..chatChanged(gone);
    await tester.pumpAndSettle();
    // Which machines, filter, inbox, search, settings.
    for (var i = 0; i < 5; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    // The list loses the focus and is covered in the same frame.
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(app.navigator.place.covers, [const SettingsCover()]);
    expect(find.semantics.byLabel('Settings'), findsAny);
    semantics.dispose();
  });

  for (final look in [AppLooks.cupertino, AppLooks.material]) {
    testWidgets(
      'a screen reader comes back to where it was on '
      '${look.name}',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final app = TestApp(isAndroid: !look.language.isApple)
          ..fillWithSamples();
        await app.pump(tester, look: look);
        final focused = <Object?>[];
        tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler(
          SystemChannels.accessibility,
          (message) async {
            if (message case {'type': 'focus', 'nodeId': final id}) {
              focused.add(id);
            }
            return null;
          },
        );
        final reader = tester.binding.accessibilityFocus;
        addTearDown(() => reader.value = null);
        SemanticsNode stop(String label) => find.semantics
            .byPredicate(
              (node) => '${node.label}${node.tooltip}'.contains(label),
            )
            .evaluate()
            .single;

        Future<void> visit(String label, VoidCallback open) async {
          focused.clear();
          reader.value = stop(label).id;
          open();
          await tester.pumpAndSettle();
          expect(focused, isEmpty);
          unawaited(tester.binding.handlePopRoute());
          await tester.pumpAndSettle();
          await tester.pump(const Duration(seconds: 1));
          expect(focused.last, stop(label).id, reason: label);
        }

        final chat = app.machine.allChats.firstWhere(
          (chat) => chat.ref.chatId == 'dentist',
        );
        await visit(
          'Dentist on Friday',
          () => app.navigator.go(Destination.chats, [ChatSpot(chat.ref)]),
        );
        await visit(
          'Settings',
          () => app.navigator.cover(const SettingsCover()),
        );
        semantics.dispose();
      },
      variant: TargetPlatformVariant.only(
        look.language.isApple ? TargetPlatform.iOS : TargetPlatform.android,
      ),
    );
  }

  testWidgets('a screen reader goes on when the window changes behind a menu', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final app = TestApp(isAndroid: false)..fillWithSamples();
    await app.pump(tester, look: AppLooks.cupertino);
    Future<void> resize(Size size) async {
      tester.view.physicalSize = size * tester.view.devicePixelRatio;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$size');
    }

    await resize(const Size(1280, 800));
    app.navigator.go(Destination.chats, [
      ChatSpot(app.machine.allChats.first.ref),
    ]);
    await tester.pumpAndSettle();
    unawaited(
      showFcActions(
        tester.element(find.byType(FcPage).last),
        actions: [FcAction(label: 'Rename', onSelected: () {})],
      ),
    );
    await tester.pumpAndSettle();
    // The list and the chat no longer stand side by side, and then again.
    await resize(const Size(700, 900));
    await resize(const Size(1280, 800));
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    expect(find.semantics.byLabel('Settings'), findsAny);
    semantics.dispose();
  });

  for (final look in [AppLooks.glass, AppLooks.material]) {
    testWidgets('back twice before the next picture closes two pages on '
        '${look.name}', (tester) async {
      final app = TestApp();
      await app.pump(tester, look: look);
      Future<void> twice() async {
        await tester.pumpAndSettle();
        for (var i = 0; i < 2; i++) {
          unawaited(tester.binding.handlePopRoute());
          await tester.idle();
        }
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      const pages = [MachinesSpot(), MachineSpot('phone'), ThisPhoneSpot()];
      app.navigator.place = const Place(covers: [SettingsCover(pages)]);
      await twice();
      expect(app.navigator.place.covers, [
        const SettingsCover([MachinesSpot()]),
      ]);

      app.navigator.place = const Place(
        destination: Destination.agents,
        trails: {Destination.agents: pages},
      );
      await twice();
      expect(app.navigator.place.trailOf(Destination.agents), [
        const MachinesSpot(),
      ]);
    });
  }

  testWidgets('every page and every cover opens on both platforms', (
    tester,
  ) async {
    const chat = ChatRef(
      machineId: 'phone',
      agentId: 'main',
      chatId: 'phone-chat-1',
    );
    final app = TestApp();
    await app.pump(tester, look: AppLooks.glass);
    app.machine.addChat(title: 'Plans');
    for (final spot in const <Spot>[
      ChatSpot(chat),
      ChatDetailsSpot(chat),
      ArchivedChatsSpot(),
      RoutineSpot('phone', 'r1'),
      AgentSpot('phone', 'main'),
      PersonalitySpot('phone', 'main'),
      AgentModelSpot('phone', 'main'),
      SkillsSpot('phone', 'main'),
      SkillSpot('phone', 'main', 'git'),
      MemorySpot('phone', 'main'),
      FilesSpot('phone', 'main'),
      FileSpot('phone', 'main', 'a.md'),
      AbilitiesSpot('phone', 'main'),
      AskingSpot('phone', 'main'),
      AccountsSpot(),
      AccountSpot('anthropic'),
      MachinesSpot(),
      MachineSpot('phone'),
      ThisPhoneSpot(),
      ConnectionsSpot(),
      ConnectionSpot('c1'),
      HelperSpot('n1'),
      ChannelsSpot(),
      ChannelSpot('telegram'),
      ChannelGroupSpot('telegram', '-100'),
      ServicesSpot(),
      ServiceSpot('github'),
      WebSearchSpot(),
      EmailSpot(),
      EmailAccountSpot('ana-gmail-com'),
      LinuxSpot(),
      LendingSpot(),
      OtherAppsSpot(),
      LendingToSpot('phone', 'main'),
      LendingHistorySpot(),
      NotificationsSpot(),
      VoiceSpot(),
      AppearanceSpot(),
      PrivacySpot(),
      StorageSpot(),
      UsageSpot(),
      HelpSpot(),
      AdvancedSpot(),
      LogSpot(),
      AboutSpot(),
    ]) {
      app.navigator.place = Place(
        covers: [
          SettingsCover([spot]),
        ],
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull, reason: spot.name);
      expect(find.byType(FcPage), findsWidgets, reason: spot.name);
    }
    for (final cover in const <Cover>[
      SearchCover(),
      WelcomeCover(),
      AddAccountCover(),
      AddAccountCover('anthropic'),
      AddMachineCover(),
      SignInAgainCover('phone'),
      NewAgentCover(),
      FindSkillsCover('main'),
      RoutineCover(),
      TalkCover(chat),
    ]) {
      app.navigator.place = Place(covers: [cover]);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull, reason: cover.name);
    }
    app.navigator.place = const Place();
    await tester.pumpAndSettle();
  });

  group('with room for two panes', () {
    for (final look in [AppLooks.iPad, AppLooks.tablet]) {
      testWidgets('there is always something beside a list, ${look.name}', (
        tester,
      ) async {
        final app = TestApp();
        await app.pump(tester, look: look);
        final chat = app.navigator.place.trailOf(Destination.chats).single;
        expect((chat as ChatSpot).chat.isUnborn, isTrue);
        expect(find.byType(NewChatBar), findsNothing);
        expect(find.byType(FcComposer), findsOneWidget);

        app.navigator.select(Destination.agents);
        await tester.pumpAndSettle();
        expect(app.navigator.place.trailOf(Destination.agents), [
          const AgentSpot('phone', 'default'),
        ]);
        expect(find.byType(AgentPage), findsOneWidget);

        app.navigator.cover(const SettingsCover());
        await tester.pumpAndSettle();
        expect(find.byType(AccountsPage), findsOneWidget);
        // Back leaves the settings, and not the page nobody has opened.
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(app.navigator.place.covers, isEmpty);
      });
    }

    testWidgets('a narrow window shows the list again', (tester) async {
      final app = TestApp();
      await app.pump(
        tester,
        look: AppLooks.iPad,
        at: const Place(covers: [SettingsCover()]),
      );
      expect(find.byType(AccountsPage), findsOneWidget);
      tester.view.physicalSize = Size(
        400 * tester.view.devicePixelRatio,
        834 * tester.view.devicePixelRatio,
      );
      await tester.pumpAndSettle();
      expect(find.byType(AccountsPage), findsNothing);
      expect(find.byType(SettingsPage), findsOneWidget);
      expect(app.navigator.place.covers, [const SettingsCover()]);

      // There it opens like any other page.
      await tester.tap(
        find.descendant(
          of: find.byType(SettingsPage),
          matching: find.text('AI account'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AccountsPage), findsOneWidget);
    });

    for (final (name, text) in [
      ('nobody has written in gives way to the list', null),
      ('somebody writes in stays', 'Buy bread'),
    ]) {
      testWidgets('in a narrow window a new chat that $name', (tester) async {
        final app = TestApp();
        await app.pump(tester, look: AppLooks.iPad);
        if (text != null) {
          await tester.enterText(find.byType(EditableText), text);
          await tester.pumpAndSettle();
        }
        tester.view.physicalSize = Size(
          400 * tester.view.devicePixelRatio,
          834 * tester.view.devicePixelRatio,
        );
        await tester.pumpAndSettle();
        expect(
          find.byType(NewChatBar).hitTestable(),
          text == null ? findsOneWidget : findsNothing,
        );
        expect(
          find.widgetWithText(FcComposer, 'Buy bread'),
          text == null ? findsNothing : findsOneWidget,
        );
      });
    }

    testWidgets('one pane opens nothing by itself', (tester) async {
      final app = TestApp();
      await app.pump(tester, look: AppLooks.glass);
      expect(app.navigator.place, const Place());
      expect(find.byType(NewChatBar), findsOneWidget);
    });
  });
}
