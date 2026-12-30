import 'package:fc_design/fc_design.dart' show FcAppearance;
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import '../features/machines/worlds.dart';
import '../support/app_harness.dart';

/// Somebody who does not see the screen: hears one stop after the other, and acts on
/// one of them with what it offers.
final class _Listener {
  const _Listener(this.tester);

  final WidgetTester tester;

  Iterable<SemanticsNode> get _stops =>
      tester.semantics.simulatedAccessibilityTraversal();

  List<String> get heard => [for (final stop in _stops) _say(stop)];

  static String _say(SemanticsNode stop) {
    final data = stop.getSemanticsData();
    return [data.label, data.tooltip, data.value, data.hint]
        .firstWhere((text) => text.isNotEmpty, orElse: () => 'nothing')
        // Text of others is kept in its own direction by marks that nobody hears.
        .replaceAll(RegExp('[\u202a-\u202e\u2066-\u2069]'), '')
        .replaceAll('\n', ', ');
  }

  static bool _isAbout(String said, String words) =>
      said.startsWith(words) || said.contains(', $words');

  /// The first stop that says [words], or begins one of its parts with them.
  SemanticsNode _stopAt(String words, {bool exactly = false}) =>
      _stops.firstWhere(
        (stop) => exactly ? _say(stop) == words : _isAbout(_say(stop), words),
        orElse: () => fail('“$words” is not in $heard'),
      );

  /// Goes on beyond the edges of the screen until [words] are there: first to what
  /// follows, then back.
  Future<void> _find(String words, {bool onlyForward = false}) async {
    for (final way in [
      SemanticsAction.scrollUp,
      if (!onlyForward) SemanticsAction.scrollDown,
    ]) {
      for (var page = 0; page < 12; page++) {
        if (heard.any((said) => _isAbout(said, words))) return;
        final lists = find.semantics.byAction(way).evaluate();
        if (lists.isEmpty) break;
        lists.last.owner!.performAction(lists.last.id, way);
        await tester.pumpAndSettle();
      }
    }
  }

  /// Hears all of [parts], one after the other, without going back for one.
  Future<void> hearInOrder(List<String> parts) async {
    await _find(parts.first);
    for (final (i, part) in parts.indexed) {
      await _find(part, onlyForward: true);
      final stops = heard;
      final at = stops.indexWhere((said) => _isAbout(said, part));
      expect(at, isNot(-1), reason: '“$part” is not in $stops');
      if (i == 0) continue;
      final before = stops.indexWhere((said) => _isAbout(said, parts[i - 1]));
      expect(before, lessThan(at), reason: '“$part” comes too early in $stops');
    }
  }

  Future<void> press(String words, {bool exactly = false}) async {
    await _find(words);
    final stop = _stopAt(words, exactly: exactly);
    expect(
      stop.getSemanticsData().hasAction(SemanticsAction.tap),
      isTrue,
      reason: 'a double tap on “$words”',
    );
    stop.owner!.performAction(stop.id, SemanticsAction.tap);
    await _rest();
  }

  /// Also what waits for a moment without typing.
  Future<void> _rest() async {
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  /// Takes [action] from the list of actions of a stop.
  Future<void> choose(String words, String action) async {
    await _find(words);
    final stop = _stopAt(words);
    final ids = stop.getSemanticsData().customSemanticsActionIds ?? const [];
    final id = ids.firstWhere(
      (id) => CustomSemanticsAction.getAction(id)?.label == action,
      orElse: () => fail('“$words” has no action “$action”'),
    );
    stop.owner!.performAction(stop.id, SemanticsAction.customAction, id);
    await tester.pumpAndSettle();
  }

  Future<void> write(String field, String text) async {
    await press(field);
    tester.testTextInput.enterText(text);
    await _rest();
  }
}

Place _settings(Spot spot) => Place(
  covers: [
    SettingsCover([spot]),
  ],
);

/// What people do with the app, without a look at it.
final Map<String, (Place, Future<void> Function(TestApp, _Listener))> _tasks = {
  'allows what an agent asks for': (
    const Place(),
    (app, listener) async {
      await listener.press('Molty, Dentist on Friday');
      // What it is about comes before the answers to it.
      for (final answer in ['Don’t allow', 'Allow once']) {
        await listener.hearInOrder([
          'Molty wants to add an event to your calendar',
          'Dentist · Fri',
          answer,
        ]);
      }
      await listener.press('Allow once');
      expect(app.chatNamed('Dentist on Friday').calls, ['decide once']);
    },
  ),
  'denies what an agent asks for': (
    const Place(),
    (app, listener) async {
      await listener.press('5 need you');
      await listener.press('Molty wants to add an event');
      await listener.press('Don’t allow');
      expect(app.chatNamed('Dentist on Friday').calls, ['decide deny']);
    },
  ),
  'answers questions': (
    const Place(),
    (app, listener) async {
      await listener.press('Otto, Dinner for six');
      await listener.press('No nuts');
      await listener.press('An hour');
      await listener.press('Send answers');
      expect(app.chatNamed('Dinner for six').calls, ['answer']);
    },
  ),
  'writes a message': (
    const Place(),
    (app, listener) async {
      await listener.press('Molty, Trip to Lisbon');
      await listener.write('Ask Molty anything', 'Book the tickets');
      await listener.press('Send');
      expect(
        app.chatNamed('Trip to Lisbon').sent.single.text,
        'Book the tickets',
      );
    },
  ),
  'adds a photo and takes one away': (
    const Place(),
    (app, listener) async {
      LocalFile photo(String name) => LocalFile(
        id: name,
        name: '$name.jpg',
        mimeType: 'image/jpeg',
        size: 20000,
        path: '/tmp/$name.jpg',
        read: (_) => const Stream.empty(),
      );
      await listener.press('Molty, Trip to Lisbon');
      for (final name in ['beach', 'harbor']) {
        app.outside.chosen = [photo(name)];
        await listener.press('Add photos, files and more');
        await listener.press('Photos');
      }
      await listener.press('Remove, beach.jpg');
      await listener.write('Ask Molty anything', 'Where is this?');
      await listener.press('Send');
      final sent = app.chatNamed('Trip to Lisbon').sent.single;
      expect([for (final file in sent.files) file.name], ['harbor.jpg']);
    },
  ),
  'changes the model': (
    const Place(),
    (app, listener) async {
      await listener.press('Molty, Trip to Lisbon');
      // The button is there as soon as somebody writes.
      await listener.press('Ask Molty anything');
      await listener.press('Claude Sonnet 5.6');
      expect(
        listener.heard.where((said) => said.startsWith('Thinking')),
        hasLength(1),
      );
      await listener.press('Claude Haiku');
      expect(app.chatNamed('Trip to Lisbon').calls.first, contains('haiku'));
    },
  ),
  'changes a routine': (
    const Place(destination: Destination.routines),
    (app, listener) async {
      await listener.press('Morning briefing, Weekdays');
      await listener.press('Edit');
      await listener.press('Repeat');
      await listener.press('Every day');
      await listener.press('Save');
      await listener.press('Back');
      expect(listener.heard, contains(contains('Every day at 7:30')));
    },
  ),
  'connects a machine': (
    _settings(const MachinesSpot()),
    (app, listener) async {
      final machine = newMachine();
      app.fleet
        ..places['laptop.local'] = laptop
        ..signInSteps = [SignInDone(machine)];
      await listener.press('Connect a machine');
      await listener.write('Address, link or code', 'laptop.local');
      await listener.press('Continue');
      await listener.press('Open sign-in');
      expect(listener.heard, contains('Laptop is connected'));
      app.fleet.add(machine);
      await listener.press('Start chatting');
      expect(listener.heard, contains(startsWith('Ask Iris anything')));
    },
  ),
  'restores a backup': (
    _settings(const StorageSpot()),
    (app, listener) async {
      app.thisPhone.storage.isBackupLocked = true;
      app.outside.chosen = [
        LocalFile(
          id: 'backup',
          name: 'old.fcbackup',
          mimeType: 'application/octet-stream',
          size: 4000000,
          path: '/tmp/old.fcbackup',
          read: (_) => const Stream.empty(),
        ),
      ];
      await listener.press('Restore a backup');
      await listener.write('Password of the backup', 'open sesame');
      await listener.press('Replace everything');
      expect(app.thisPhone.calls, ['bring back /tmp/old.fcbackup']);
      await listener.press('Close');
      expect(listener.heard, contains('Restore a backup'));
    },
  ),
  'archives a chat and takes it back': (
    const Place(),
    (app, listener) async {
      const row = 'Nova, What the lease says about pets';
      await listener.choose(row, 'Archive');
      expect(listener.heard, isNot(contains(contains(row))));
      await listener.press('Undo');
      expect(listener.heard, contains(contains(row)));
    },
  ),
  'lets somebody sign in': (
    Place.inbox,
    (app, listener) async {
      await listener.hearInOrder([
        'Firefox on macOS wants to sign in',
        'Which number does the other screen show?',
        'The other screen shows 64',
      ]);
      await listener.press('The other screen shows 64');
      expect(app.thisPhone.calls.single, contains(' 64 '));
    },
  ),
  'turns a routine off': (
    const Place(destination: Destination.routines),
    (app, listener) async {
      await listener.press('Morning briefing, on schedule');
      expect(app.thisPhone.calls, isEmpty);
      expect(app.machine.routines!.calls, isNotEmpty);
    },
  ),
  'makes the app dark': (
    _settings(const AppearanceSpot()),
    (app, listener) async {
      await listener.press('Dark');
      expect(app.preferences.appearance.value, FcAppearance.dark);
    },
  ),
};

/// Without the bars of iOS 26, which the system draws and reads itself. As large as
/// Android makes it, and from right to left on iOS: where most of what
/// breaks for the eye breaks for the ear as well.
final _looks = [
  AppLooks.cupertino,
  AppLooks.material,
  FcLook(
    AppLooks.material.language,
    size: AppLooks.material.size,
    padding: AppLooks.material.padding,
    textScale: 3.1,
  ),
  FcLook(
    AppLooks.cupertino.language,
    size: AppLooks.cupertino.size,
    padding: AppLooks.cupertino.padding,
    direction: TextDirection.rtl,
  ),
];

void main() {
  for (final look in _looks) {
    final name = '${look.name}, text ${look.textScale}, ${look.direction.name}';
    for (final MapEntry(key: task, value: (at, act)) in _tasks.entries) {
      testWidgets('$task, $name', (tester) async {
        final app = TestApp(isAndroid: !look.theme.isApple)..fillWithSamples();
        await app.pump(tester, at: at, look: look);
        await act(app, _Listener(tester));
      });
    }

    testWidgets('starts for the first time, $name', (tester) async {
      final app = TestApp(
        isAndroid: !look.theme.isApple,
        preferences: {'welcomed': false},
        thisPhone: FakeThisPhone(
          agents: [agentNamed('FlutterClaw', emoji: '')],
          accounts: [
            for (final account in sampleAccounts)
              accountNamed(account.id, account.name, isConnected: false),
          ],
        ),
      );
      await app.pump(
        tester,
        at: const Place(covers: [WelcomeCover()]),
        look: look,
      );
      final listener = _Listener(tester);
      await listener.press('Set up this phone');
      await listener.press('Anthropic');
      await listener.write('API key', 'sk-ant-1234567890');
      await listener.press('Connect', exactly: true);
      await listener.press('Continue');
      await listener.press('Continue');
      expect(listener.heard, contains('Your phone is now a server'));
      await listener.press('Continue');
      await listener.press('Write in the app');
      expect(listener.heard, contains(startsWith('Ask Molty anything')));
    });
  }
}
