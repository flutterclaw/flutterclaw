import 'package:fc_client/fc_client.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/navigation/app_navigator.dart';
import 'package:flutterclaw/app/state/preferences.dart';
import 'package:flutterclaw/boot/window/app_window.dart';
import 'package:flutterclaw/boot/window/last_place.dart';
import 'package:flutterclaw/words/words.dart';

final _words = lookupWords(const Locale('en'));

void main() {
  group('the app opens', () {
    final now = DateTime(2026, 3, 18, 9, 41);
    final preferences = Preferences.inMemory({'welcomed': true});
    final navigator = AppNavigator(
      home: (_) => const SizedBox(),
      buildCover: (_, _, _) => const SizedBox(),
    );
    final isVisible = LiveValue(true);
    final keeper = PlaceKeeper(
      navigator: navigator,
      preferences: preferences,
      isVisible: isVisible,
      now: () => now,
    );
    setUpAll(() async {
      keeper.start();
      navigator.go(Destination.routines, const [RoutineSpot('phone', 'news')]);
      isVisible.value = false;
      await pumpEventQueue();
    });
    tearDownAll(keeper.close);

    test('where the user was a moment ago', () {
      final place = firstPlace(
        preferences,
        now: now.add(const Duration(minutes: 59)),
      );
      expect(place.destination, Destination.routines);
      expect(place.trailOf(Destination.routines), [
        const RoutineSpot('phone', 'news'),
      ]);
    });

    test('at the beginning on another day, or when the clock was set', () {
      for (final other in [
        now.add(const Duration(minutes: 61)),
        now.subtract(const Duration(minutes: 1)),
      ]) {
        expect(firstPlace(preferences, now: other), const Place());
      }
    });

    test('with the welcome until the user went through it', () {
      final place = firstPlace(Preferences.inMemory(), now: now);
      expect(place.covers, [const WelcomeCover()]);
    });
  });

  testWidgets('a page says that nothing opens, and tries again', (
    tester,
  ) async {
    final opening = LiveValue<Opening>(const OpeningGoesOn());
    var tries = 0;
    await tester.pumpWidget(
      AppWindow(
        opening: opening,
        preferences: Preferences.inMemory(),
        onRetry: () => tries++,
      ),
    );
    expect(find.byType(ColoredBox), findsOneWidget);
    opening.value = const OpeningFailed();
    await tester.pumpAndSettle();
    expect(find.text(_words.bootStuckTitle), findsOneWidget);
    await tester.tap(find.text(_words.appTryAgain));
    await tester.pumpAndSettle();
    expect(tries, 1);
  });
}
