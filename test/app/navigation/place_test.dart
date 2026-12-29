import 'package:fc_client/fc_client.dart' show ChatRef;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/navigation/place.dart';

const _chat = ChatRef(machineId: 'studio', agentId: 'main', chatId: 'a/b,c %?');
const _agent = AgentSpot('phone', 'main');

void main() {
  test('a place survives as an address, whatever its names contain', () {
    const place = Place(
      destination: Destination.agents,
      trails: {
        Destination.agents: [
          _agent,
          FilesSpot('phone', 'main', 'notes/2026, new'),
          FileSpot('phone', 'main', 'notes/2026, new/ä & ö?.md'),
        ],
        Destination.chats: [ChatSpot(_chat)],
      },
      covers: [
        SettingsCover([ThisPhoneSpot(), ChannelSpot('telegram')]),
        AddAccountCover('anthropic'),
      ],
    );
    final uri = Uri.parse('${place.toUri()}');
    expect(Place.fromUri(uri), place);
    expect(uri.path, startsWith('/agents/'));
  });

  test('the addresses of the inbox from before still lead there', () {
    expect(Place.fromUri(Uri.parse('/inbox')), Place.inbox);
    expect(
      Place.fromUri(Uri.parse('/inbox/routine,studio,r1?agents=accounts')),
      const Place(
        trails: {
          Destination.chats: [InboxSpot(), RoutineSpot('studio', 'r1')],
          Destination.agents: [AccountsSpot()],
        },
      ),
    );
  });

  test('every page can be written and read again', () {
    const spots = <Spot>[
      ChatSpot(_chat),
      ChatDetailsSpot(_chat),
      ArchivedChatsSpot(),
      InboxSpot(),
      RoutineSpot('phone', 'r1'),
      _agent,
      PersonalitySpot('phone', 'main'),
      AgentModelSpot('phone', 'main'),
      SkillsSpot('phone', 'main'),
      SkillSpot('phone', 'main', 'git/review'),
      MemorySpot('phone', 'main'),
      FilesSpot('phone', 'main'),
      FileSpot('phone', 'main', 'a/b.md'),
      AbilitiesSpot('phone', 'main'),
      AskingSpot('phone', 'main'),
      AccountsSpot(),
      AccountSpot('anthropic'),
      MachinesSpot(),
      MachineSpot('studio'),
      ThisPhoneSpot(),
      ServerTestSpot(),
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
      EmailAccountSpot('me-example-com'),
      LinuxSpot(),
      LendingSpot(),
      OtherAppsSpot(),
      LendingToSpot('studio', 'main'),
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
    ];
    for (final spot in spots) {
      expect(Spot.parse(spot.name, spot.arguments), spot, reason: spot.name);
    }
    expect({for (final spot in spots) spot.name}, hasLength(spots.length));

    const covers = <Cover>[
      SettingsCover(),
      SearchCover(),
      WelcomeCover(),
      ServerModeCover(),
      AddAccountCover(),
      AddAccountCover('openai'),
      AddMachineCover(),
      AddMachineCover('oc-pair://x'),
      SignInAgainCover('studio'),
      NewAgentCover(),
      FindSkillsCover('main'),
      RoutineCover(),
      RoutineCover(machineId: 'phone', routineId: 'r1'),
      TalkCover(_chat),
    ];
    for (final cover in covers) {
      expect(Cover.parse(cover.name, cover.arguments, const []), cover);
    }
  });

  test('what this version does not know is left out', () {
    final place = Place.fromUri(
      Uri.parse(
        '/chats/hologram,1/chat,studio?agents=agent,phone,main&moon=x&over=teleport&over=settings/about/x',
      ),
    );
    expect(
      place,
      const Place(
        trails: {
          Destination.chats: [],
          Destination.agents: [_agent],
        },
        covers: [
          SettingsCover([AboutSpot()]),
        ],
      ),
    );
    expect(Place.fromUri(Uri.parse('/nowhere')), const Place());
    expect(Place.fromUri(Uri()), const Place());
  });

  test('a list replaces what is open, a page goes on top', () {
    const inList = Standing.inDestination(Destination.agents, 0);
    const inAgent = Standing.inDestination(Destination.agents, 1);
    var place = const Place(destination: Destination.agents)
        .opened(_agent, from: inList)
        .opened(const SkillsSpot('phone', 'main'), from: inAgent)
        .opened(const MemorySpot('phone', 'main'), from: inAgent);
    expect(place.trailOf(Destination.agents), [
      _agent,
      const MemorySpot('phone', 'main'),
    ]);
    expect(place.openedFrom(inList), _agent);

    place = place.opened(const AgentSpot('phone', 'second'), from: inList);
    expect(place.trailOf(Destination.agents), [
      const AgentSpot('phone', 'second'),
    ]);
    expect(place.closed(inAgent).trailOf(Destination.agents), isEmpty);
  });

  test('settings have pages of their own, below what covers them', () {
    var place = const Place()
        .covered(const SettingsCover())
        .opened(const MachinesSpot(), from: const Standing.inCover(0, 0));
    expect(place.top, const Standing.inCover(0, 1));
    place = place.covered(const AddMachineCover());
    expect(place.closed(const Standing.inCover(1, 0)).covers, [
      const SettingsCover([MachinesSpot()]),
    ]);
    expect(place.uncovered().covers, isEmpty);
  });

  test('after a restart, tasks are gone and pages are back', () {
    final place = const Place()
        .covered(const SettingsCover([AboutSpot()]))
        .covered(const AddMachineCover('secret'));
    expect(place.restored.covers, [
      const SettingsCover([AboutSpot()]),
    ]);
  });

  test('a chat keeps its place when it gets its name', () {
    final fresh = ChatRef.unborn(machineId: 'studio', agentId: 'main');
    final place = Place(
      trails: {
        Destination.chats: [ChatSpot(fresh), ChatDetailsSpot(fresh)],
      },
    ).renamed(ChatSpot(fresh), const ChatSpot(_chat));
    expect(place.trailOf(Destination.chats).first, const ChatSpot(_chat));
  });
}
