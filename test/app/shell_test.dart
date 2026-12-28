import 'package:fc_design/fc_design.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/agents/agents_page.dart';
import 'package:flutterclaw/features/chats/chats_page.dart';
import 'package:flutterclaw/features/settings/about_page.dart';
import 'package:flutterclaw/features/settings/settings_page.dart';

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

  testWidgets('the inbox counts what waits', (tester) async {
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
    expect(find.text('1'), findsOneWidget);
    expect(find.semantics.byLabel('1 needs you\nInbox'), findsOne);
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
      LinuxSpot(),
      LendingSpot(),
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
}
