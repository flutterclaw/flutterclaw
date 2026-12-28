import 'package:fc_design/testing.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_harness.dart';

/// Every page that stands for a kind of page, as someone meets them who sees,
/// hears or moves differently.
final Map<String, Place Function(TestApp app)> _places = {
  'chats': (_) => const Place(),
  'a chat': (app) => _chat(app.chatNamed('Trip to Lisbon')),
  'a chat that asks': (app) => _chat(app.chatNamed('Dentist on Friday')),
  'the details of a chat': (app) {
    final chat = app.chatNamed('Trip to Lisbon').ref;
    return _in(Destination.chats, [ChatSpot(chat), ChatDetailsSpot(chat)]);
  },
  'archived chats': (_) => _in(Destination.chats, const [ArchivedChatsSpot()]),
  'inbox': (_) => const Place(destination: Destination.inbox),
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
    'linux': LinuxSpot(),
    'lending': LendingSpot(),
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

/// What is on the screen and takes a tap, by its name.
Map<String, Rect> _tappable(WidgetTester tester) {
  final found = <String, Rect>{};
  final screen = Offset.zero & tester.view.physicalSize;
  void visit(SemanticsNode node, Matrix4 to) {
    final here = to.clone();
    if (node.transform case final own?) here.multiply(own);
    final data = node.getSemanticsData();
    final rect = MatrixUtils.transformRect(here, node.rect);
    if (!node.isMergedIntoParent &&
        !node.isInvisible &&
        data.hasAction(SemanticsAction.tap) &&
        !data.flagsCollection.isLink &&
        screen.contains(rect.topLeft) &&
        screen.contains(rect.bottomRight)) {
      final name = data.label.isEmpty ? data.tooltip : data.label;
      // A field adds its hint once it has the focus.
      found[name.split('\n').first] = Rect.fromPoints(
        rect.topLeft / tester.view.devicePixelRatio,
        rect.bottomRight / tester.view.devicePixelRatio,
      );
    }
    node.visitChildren((child) {
      visit(child, here);
      return true;
    });
  }

  final root = tester
      .binding
      .renderViews
      .first
      .owner!
      .semanticsOwner!
      .rootSemanticsNode!;
  visit(root, Matrix4.identity());
  return found;
}

/// Where every color and surface of the app is met.
const _colorful = [
  'chats', 'a chat', 'a chat that asks', 'inbox', 'routines', 'an agent', //
  'settings', 'lending', 'usage', 'welcome', 'a new account', 'a new agent',
];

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

      testWidgets('can be used with the keys alone', (tester) async {
        final app = TestApp()..fillWithSamples();
        await app.pump(tester, at: at(app), look: AppLooks.material);
        final reached = <String>{};
        for (var step = 0; step < 80; step++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pumpAndSettle();
          final node = FocusManager.instance.primaryFocus;
          if (node?.context?.findRenderObject() case final RenderBox box
              when box.hasSize && node is! FocusScopeNode) {
            final place = node!.rect.inflate(1);
            final isField = tester.testTextInput.isVisible;
            for (final MapEntry(key: label, value: target) in _tappable(
              tester,
            ).entries) {
              if (place.contains(target.center) ||
                  // A field is larger than the line in it.
                  isField && target.contains(place.center)) {
                reached.add(label);
              }
            }
          }
        }
        final missed = _tappable(tester).keys.toSet().difference(reached);
        expect(missed, isEmpty);
      });
    });
  }
}
