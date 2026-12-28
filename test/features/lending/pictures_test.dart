import 'package:fc_core/fc_core.dart' show CancelToken;
import 'package:fc_phone/fc_phone.dart' show PermissionState, PhoneAbility;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/lending/borrowers.dart';

import '../../support/app_harness.dart';
import 'lending_samples.dart';

Place _at(Spot spot) => const Place().covered(SettingsCover([spot]));

const _small = [
  AppLooks.glass,
  AppLooks.materialDark,
  AppLooks.materialLargeText,
];

void main() {
  for (final look in AppLooks.all) {
    testWidgets('what agents can use, ${look.name}', (tester) async {
      final app = TestApp();
      await lendToStudio(app);
      await app.pump(
        tester,
        at: _at(const LendingSpot()),
        look: look,
        picture: true,
      );
      expect(tester.takeException(), isNull);
      await tester.shoot('lending/phone ${look.name}');
    });
  }

  for (final look in [
    AppLooks.glass,
    AppLooks.glassDark,
    AppLooks.material,
    AppLooks.materialDark,
    AppLooks.materialLargeText,
  ]) {
    testWidgets('other machines, ${look.name}', (tester) async {
      final app = TestApp();
      await lendToStudio(app);
      await app.lending.book.lend('server');
      await app.pump(
        tester,
        at: _at(const LendingSpot()),
        look: look,
        picture: true,
      );
      await tester.tap(find.text(shownWords.lendingOthers));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.shoot('lending/others ${look.name}');
    });

    testWidgets('one agent, ${look.name}', (tester) async {
      final app = TestApp();
      await lendToStudio(app);
      addHistory(app);
      await app.pump(
        tester,
        at: _at(const LendingToSpot('studio', 'default')),
        look: look,
        picture: true,
      );
      expect(tester.takeException(), isNull);
      await tester.shoot('lending/agent ${look.name}');
    });

    testWidgets('all agents of a machine, ${look.name}', (tester) async {
      final app = TestApp();
      await lendToStudio(app);
      await app.lending.book.lend('server');
      await app.pump(
        tester,
        at: _at(const LendingToSpot('server', everyAgent)),
        look: look,
        picture: true,
      );
      expect(tester.takeException(), isNull);
      await tester.shoot('lending/every ${look.name}');
    });

    testWidgets('history, ${look.name}', (tester) async {
      final app = TestApp();
      await lendToStudio(app);
      addHistory(app);
      await app.pump(
        tester,
        at: _at(const LendingHistorySpot()),
        look: look,
        picture: true,
      );
      expect(tester.takeException(), isNull);
      await tester.shoot('lending/history ${look.name}');
    });
  }

  for (final look in _small) {
    testWidgets('the sheet of the contacts, ${look.name}', (tester) async {
      final app = TestApp();
      await lendToStudio(app);
      app.phone.setPermission(PhoneAbility.contacts, PermissionState.granted);
      await app.pump(
        tester,
        at: _at(const LendingToSpot('studio', 'default')),
        look: look,
        picture: true,
      );
      await tester.tap(find.text(shownWords.abilityContacts));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.shoot('lending/contacts ${look.name}');
    });

    testWidgets('the sheet of the calendar, ${look.name}', (tester) async {
      final app = TestApp();
      await lendToStudio(app);
      app.phone.setPermission(PhoneAbility.calendar, PermissionState.granted);
      await app.pump(
        tester,
        at: _at(const LendingToSpot('studio', 'default')),
        look: look,
        picture: true,
      );
      await tester.tap(find.text(shownWords.abilityCalendar));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.shoot('lending/calendar ${look.name}');
    });

    testWidgets('a waiting request, ${look.name}', (tester) async {
      final app = TestApp();
      await lendToStudio(app);
      final cancel = CancelToken();
      final answer = app.addLending(cancel);
      await app.pump(
        tester,
        at: _at(const LendingToSpot('studio', 'default')),
        look: look,
        picture: true,
      );
      expect(tester.takeException(), isNull);
      await tester.shoot('lending/waiting ${look.name}');
      cancel.cancel();
      await answer;
    });

    testWidgets('nothing yet, ${look.name}', (tester) async {
      final app = TestApp()..fillWithSamples();
      await app.pump(
        tester,
        at: _at(const LendingHistorySpot()),
        look: look,
        picture: true,
      );
      expect(tester.takeException(), isNull);
      await tester.shoot('lending/history empty ${look.name}');
    });
  }

  for (final look in [AppLooks.iPad, AppLooks.tablet]) {
    testWidgets('an agent beside the settings, ${look.name}', (tester) async {
      final app = TestApp();
      await lendToStudio(app);
      addHistory(app);
      await app.pump(
        tester,
        at: _at(const LendingToSpot('studio', 'default')),
        look: look,
        picture: true,
      );
      expect(tester.takeException(), isNull);
      await tester.shoot('lending/beside ${look.name}');
    });
  }

  for (final (look, targets) in [
    (AppLooks.glass, iOSTapTargetGuideline),
    (AppLooks.material, androidTapTargetGuideline),
  ]) {
    for (final spot in const <Spot>[
      LendingSpot(),
      LendingToSpot('studio', 'default'),
      LendingHistorySpot(),
    ]) {
      testWidgets('$spot can be used and rests, ${look.name}', (tester) async {
        final handle = tester.ensureSemantics();
        final app = TestApp();
        await lendToStudio(app);
        addHistory(app);
        await app.pump(tester, at: _at(spot), look: look);
        await expectLater(tester, meetsGuideline(targets));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        expect(tester.binding.hasScheduledFrame, isFalse);
        handle.dispose();
      });
    }
  }
}
