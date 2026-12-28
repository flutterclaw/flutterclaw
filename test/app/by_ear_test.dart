import 'package:fc_design/fc_design.dart' show FcAppearance;
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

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
        .replaceAll('\n', ', ');
  }

  /// The first stop that says [words], or begins one of its parts with them.
  SemanticsNode _stopAt(String words) => _stops.firstWhere(
    (stop) => _say(stop).startsWith(words) || _say(stop).contains(', $words'),
    orElse: () => fail('“$words” is not in $heard'),
  );

  Future<void> press(String words) async {
    final stop = _stopAt(words);
    expect(
      stop.getSemanticsData().hasAction(SemanticsAction.tap),
      isTrue,
      reason: 'a double tap on “$words”',
    );
    stop.owner!.performAction(stop.id, SemanticsAction.tap);
    await tester.pumpAndSettle();
  }

  /// Takes [action] from the list of actions of a stop.
  Future<void> choose(String words, String action) async {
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
    await tester.pumpAndSettle();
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
      expect(
        listener.heard,
        containsAllInOrder([
          'Molty wants to add an event to your calendar',
          startsWith('Dentist · Fri'),
          'Don’t allow',
          'Allow once',
        ]),
      );
      await listener.press('Allow once');
      expect(app.chatNamed('Dentist on Friday').calls, ['decide once']);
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
    const Place(destination: Destination.inbox),
    (app, listener) async {
      expect(
        listener.heard,
        containsAllInOrder([
          'Firefox on macOS wants to sign in',
          'Which number does the other screen show?',
          'The other screen shows 64',
        ]),
      );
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

void main() {
  for (final MapEntry(key: name, value: (at, act)) in _tasks.entries) {
    for (final look in [AppLooks.glass, AppLooks.material]) {
      testWidgets('$name, ${look.name}', (tester) async {
        final app = TestApp(isAndroid: !look.theme.isApple)..fillWithSamples();
        await app.pump(tester, at: at, look: look);
        await act(app, _Listener(tester));
      });
    }
  }
}
