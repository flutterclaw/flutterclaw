import 'package:fc_design/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_harness.dart';

/// Every page that stands for a kind of page, as someone meets them who sees,
/// hears or moves differently.
final Map<String, Place Function(TestApp app)> _places = {
  'chats': (_) => const Place(),
  'a chat': (app) => _chat(app.chatNamed('Trip to Lisbon')),
  'a chat that asks': (app) => _chat(app.chatNamed('Dentist on Friday')),
  'a chat with questions': (app) => _chat(app.chatNamed('Dinner for six')),
  'the details of a chat': (app) {
    final chat = app.chatNamed('Trip to Lisbon').ref;
    return _in(Destination.chats, [ChatSpot(chat), ChatDetailsSpot(chat)]);
  },
  'archived chats': (_) => _in(Destination.chats, const [ArchivedChatsSpot()]),
  'inbox': (_) => Place.inbox,
  'routines': (_) => const Place(destination: Destination.routines),
  'a routine': (_) =>
      _in(Destination.routines, const [RoutineSpot('phone', 'briefing')]),
  'agents': (_) => const Place(destination: Destination.agents),
  'an agent': (_) => _agent(const []),
  'the personality of an agent': (_) =>
      _agent(const [PersonalitySpot('phone', 'default')]),
  'the model of an agent': (_) =>
      _agent(const [AgentModelSpot('phone', 'default')]),
  'the skills of an agent': (_) =>
      _agent(const [SkillsSpot('phone', 'default')]),
  'the memory of an agent': (_) =>
      _agent(const [MemorySpot('phone', 'default')]),
  'the files of an agent': (_) => _agent(const [FilesSpot('phone', 'default')]),
  'what an agent can use': (_) =>
      _agent(const [AbilitiesSpot('phone', 'default')]),
  'when an agent asks': (_) => _agent(const [AskingSpot('phone', 'default')]),
  'connect': (_) => _in(Destination.server, const []),
  'the server': (_) => _in(Destination.server, const [ThisPhoneSpot()]),
  'the test of the server': (_) =>
      _in(Destination.server, const [ServerTestSpot()]),
  'server mode': (_) => const Place(covers: [ServerModeCover()]),
  'settings': (_) => _settings(null),
  for (final MapEntry(key: name, value: spot) in const <String, Spot>{
    'accounts': AccountsSpot(),
    'machines': MachinesSpot(),
    'a machine': MachineSpot('studio'),
    'this phone': ThisPhoneSpot(),
    'connections': ConnectionsSpot(),
    'channels': ChannelsSpot(),
    'services': ServicesSpot(),
    'web search': WebSearchSpot(),
    'email': EmailSpot(),
    'an email account': EmailAccountSpot('ana-example-com'),
    'linux': LinuxSpot(),
    'lending': LendingSpot(),
    'using other apps': OtherAppsSpot(),
    'the history of lending': LendingHistorySpot(),
    'notifications': NotificationsSpot(),
    'voice': VoiceSpot(),
    'appearance': AppearanceSpot(),
    'privacy': PrivacySpot(),
    'storage': StorageSpot(),
    'usage': UsageSpot(),
    'help': HelpSpot(),
    'advanced': AdvancedSpot(),
    'about': AboutSpot(),
  }.entries)
    name: (_) => _settings(spot),
  'search': (_) => const Place(covers: [SearchCover()]),
  'welcome': (_) => const Place(covers: [WelcomeCover()]),
  'a new account': (_) => const Place(covers: [AddAccountCover()]),
  'the key of an account': (_) =>
      const Place(covers: [AddAccountCover('anthropic')]),
  'a new machine': (_) => const Place(covers: [AddMachineCover()]),
  'a new agent': (_) => const Place(covers: [NewAgentCover()]),
  'finding skills': (_) => const Place(covers: [FindSkillsCover('default')]),
  'a new routine': (_) => const Place(covers: [RoutineCover()]),
};

Place _in(Destination destination, List<Spot> trail) =>
    Place(destination: destination, trails: {destination: trail});

Place _chat(FakeChat chat) => _in(Destination.chats, [ChatSpot(chat.ref)]);

Place _agent(List<Spot> more) =>
    _in(Destination.agents, [const AgentSpot('phone', 'default'), ...more]);

Place _settings(Spot? spot) => Place(
  covers: [
    SettingsCover([?spot]),
  ],
);

/// A key or an address may end a line anywhere: it has no words.
final _tornCode = RegExp(r'^Torn word: .*(https?://|fc_[a-zA-Z0-9]|\w\.\w)');

/// Where every color and surface of the app is met.
const _colorful = [
  'chats', 'a chat', 'a chat that asks', 'inbox', 'routines', 'an agent', //
  'connect', 'the server', 'the test of the server', 'server mode',
  'settings', 'lending', 'usage', 'welcome', 'a new account', 'a new agent',
];

/// What a screen reader finds on the screen. With [anew] everything is described
/// again before.
Future<List<String>> _onScreen(WidgetTester tester, {bool anew = false}) async {
  if (anew) {
    void describe(RenderObject object) {
      object
        ..markNeedsSemanticsUpdate()
        ..visitChildren(describe);
    }

    tester.binding.renderViews.forEach(describe);
    await tester.pump();
  }
  return [
    for (final stop in tester.semantics.simulatedAccessibilityTraversal())
      if (!stop.getSemanticsData().flagsCollection.isHidden) stop.label,
  ];
}

/// The largest list of the page, if there is more than fits.
ScrollPosition? _list() {
  final lists = [
    for (final element in find.byType(Scrollable).evaluate())
      ((element as StatefulElement).state as ScrollableState).position,
  ].where((list) => list.axis == Axis.vertical);
  if (lists.isEmpty) return null;
  final list = lists.reduce(
    (a, b) => b.viewportDimension > a.viewportDimension ? b : a,
  );
  return list.maxScrollExtent > list.minScrollExtent ? list : null;
}

void main() {
  for (final name in _colorful) {
    for (final look in [
      AppLooks.glass,
      AppLooks.glassDark,
      AppLooks.material,
      AppLooks.materialDark,
    ]) {
      testWidgets('$name can be read, ${look.name}', (tester) async {
        final app = TestApp(isAndroid: !look.theme.isApple)..fillWithSamples();
        await app.pump(tester, at: _places[name]!(app), look: look);
        expect(await tester.findFaintText(), isEmpty);
      });
    }
  }

  for (final MapEntry(key: name, value: at) in _places.entries) {
    group(name, () {
      for (final look in [
        AppLooks.glass,
        AppLooks.material,
        AppLooks.glassLargeText,
        AppLooks.materialLargeText,
        AppLooks.glassLargestText,
      ]) {
        testWidgets('has nothing in the way, ${look.name}', (tester) async {
          final app = TestApp(isAndroid: !look.theme.isApple)
            ..fillWithSamples();
          await app.pump(tester, at: at(app), look: look);
          expect(tester.takeException(), isNull);
          expect([
            for (final obstacle in tester.findObstacles(
              target: look.theme.target,
            ))
              // A list may shorten what is told in full one tap away.
              if (!obstacle.startsWith('Cut: ') &&
                  !_tornCode.hasMatch(obstacle))
                obstacle,
          ], isEmpty);
          expect(tester.binding.hasScheduledFrame, isFalse);
        });
      }

      for (final look in [AppLooks.material, AppLooks.glassLargeText]) {
        testWidgets('ends its lines between words, ${look.name}', (
          tester,
        ) async {
          final app = TestApp(isAndroid: !look.theme.isApple)
            ..fillWithSamples();
          // Nothing but `WholeWords` keeps the syllables of Korean together.
          await app.pump(
            tester,
            at: at(app),
            look: look,
            locale: const Locale('ko'),
          );
          expect([
            for (final obstacle in tester.findObstacles(target: 0))
              if (obstacle.startsWith('Torn word: ') &&
                  !_tornCode.hasMatch(obstacle))
                obstacle,
          ], isEmpty);
        });
      }

      // In the largest text, where one part of a page is taller than the screen.
      testWidgets('is heard where it has scrolled to', (tester) async {
        final look = FcLook(
          AppLooks.material.language,
          size: AppLooks.material.size,
          padding: AppLooks.material.padding,
          textScale: 3.1,
        );
        final app = TestApp()..fillWithSamples();
        await app.pump(tester, at: at(app), look: look);
        for (final way in [1, -1]) {
          while (true) {
            final list = _list();
            if (list == null) break;
            final next = (list.pixels + way * 330).clamp(
              list.minScrollExtent,
              list.maxScrollExtent,
            );
            if (next == list.pixels) break;
            list.jumpTo(next);
            await tester.pump();
            await tester.pump();
            final heard = await _onScreen(tester);
            expect(heard, await _onScreen(tester, anew: true));
          }
        }
      });

      for (final look in [AppLooks.cupertino, AppLooks.material]) {
        testWidgets('can be used with the keys alone, ${look.name}', (
          tester,
        ) async {
          final app = TestApp(isAndroid: !look.theme.isApple)
            ..fillWithSamples();
          await app.pump(tester, at: at(app), look: look);
          expect(await tester.findKeyGaps(), isEmpty);
        });
      }
    });
  }
}
