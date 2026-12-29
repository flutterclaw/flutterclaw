import 'package:fc_core/fc_core.dart' show CancelToken;
import 'package:fc_design/fc_design.dart' show DesignLanguage, FcChip;
import 'package:fc_phone/fc_phone.dart' hide Place;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/app_harness.dart';
import 'lending_samples.dart';

Future<TestApp> _open(
  WidgetTester tester,
  Spot spot, {
  void Function(TestApp app)? arrange,
}) async {
  final app = TestApp();
  await lendToStudio(app);
  arrange?.call(app);
  await app.pump(
    tester,
    at: const Place().covered(SettingsCover([spot])),
    look: _tall,
  );
  return app;
}

void _neverAsked(TestApp app) =>
    app.phone.setPermission(PhoneAbility.location, PermissionState.notAsked);

/// So tall that whole pages are on the screen.
const _tall = FcLook(DesignLanguage.material, size: Size(412, 2600));

/// Taps a text: the last one, which is in a sheet or a dialog when there is
/// one.
Future<void> _tap(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text).last);
  await tester.pumpAndSettle();
  await tester.tap(find.text(text).last);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a permission the system refuses leads to its settings', (
    tester,
  ) async {
    final app = await _open(
      tester,
      const LendingSpot(),
      arrange: (app) => app.phone.setPermission(
        PhoneAbility.calendar,
        PermissionState.denied,
      ),
    );
    await _tap(tester, 'Calendar');
    expect(app.outside.calls, ['system settings']);
  });

  testWidgets('a locked switch says the steps and opens the page', (
    tester,
  ) async {
    final app = await _open(
      tester,
      const LendingSpot(),
      arrange: (app) => app.phone
        ..switches[PhoneAbility.notifications] = SwitchState.locked
        ..setPermission(PhoneAbility.notifications, PermissionState.notAsked),
    );
    expect(find.textContaining('Allow restricted settings'), findsOneWidget);
    expect(find.text('Off'), findsOneWidget);
    await _tap(tester, 'Off');
    expect(app.phone.requested, [PhoneAbility.notifications]);
    expect(app.outside.calls, isEmpty);
  });

  testWidgets('what nobody was asked for can be asked for here', (
    tester,
  ) async {
    final app = await _open(tester, const LendingSpot(), arrange: _neverAsked);
    await _tap(tester, 'Not asked yet');
    expect(app.phone.requested, [PhoneAbility.location]);
    expect(find.text('Not asked yet'), findsNothing);
    expect(app.outside.calls, isEmpty);
  });

  testWidgets('a machine gets the phone only when the switch is on', (
    tester,
  ) async {
    final app = await _open(tester, const LendingSpot());
    await _tap(tester, 'Other machines');
    expect(app.lending.book.isLent('server'), isFalse);
    await _tap(tester, 'Lend this phone');
    expect(app.lending.book.isLent('server'), isTrue);
    expect(find.text('All its agents'), findsOneWidget);
  });

  group('what one agent may do', () {
    const page = LendingToSpot('studio', 'default');
    AbilityAccess location(TestApp app) =>
        app.lending.book.rulesOf(vera)[PhoneAbility.location];

    testWidgets('turning something on asks the system, with a word before', (
      tester,
    ) async {
      final app = await _open(tester, page, arrange: _neverAsked);
      await _tap(tester, 'Location');
      await _tap(tester, 'Ask');
      expect(app.phone.requested, isEmpty);
      await _tap(tester, 'Continue');
      expect(app.phone.requested, [PhoneAbility.location]);
      expect(location(app).look, Access.ask);
    });

    testWidgets('stays off when the user steps back', (tester) async {
      final app = await _open(tester, page, arrange: _neverAsked);
      await _tap(tester, 'Location');
      await _tap(tester, 'Ask');
      await _tap(tester, 'Cancel');
      expect(app.phone.requested, isEmpty);
      expect(location(app).look, Access.off);
    });

    testWidgets('what it sees of a person is chosen', (tester) async {
      final app = await _open(tester, page);
      Set<ContactField> fields() =>
          app.lending.book.rulesOf(vera).scope.contactFields;
      await _tap(tester, 'Contacts');
      expect(fields(), {ContactField.phone, ContactField.email});
      await _tap(tester, 'Birthday');
      await _tap(tester, 'Phone numbers');
      expect(fields(), {ContactField.email, ContactField.birthday});
    });

    testWidgets('commands run unasked only after a second yes', (tester) async {
      final app = await _open(tester, page);
      Access shell() =>
          app.lending.book.rulesOf(vera)[PhoneAbility.shell].change;
      await _tap(tester, 'Linux');
      await _tap(tester, 'On');
      expect(shell(), Access.off);
      await _tap(tester, 'Never ask');
      expect(shell(), Access.on);
    });

    testWidgets('only what its machine can use is there', (tester) async {
      await _open(tester, page);
      expect(find.text('Calendar'), findsOneWidget);
      expect(find.text('Camera'), findsNothing);
      await tester.scrollUntilVisible(
        find.textContaining('can’t be lent to Hermes'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
    });

    testWidgets('a plugin that is missing on the machine is named', (
      tester,
    ) async {
      final app = await _open(tester, page);
      final info = app.studio.info.value;
      void warn(Trouble? warning) => app.studio.info.value = MachineInfo(
        name: info.name,
        version: info.version,
        abilities: info.abilities,
        warning: warning,
      );
      warn(
        const Trouble(
          TroubleKind.unsupported,
          missing: 'hermes-mobile-app-connector',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Studio Mac needs a plugin'), findsOneWidget);
      expect(
        find.text('hermes plugins enable hermes-mobile-app-connector'),
        findsOneWidget,
      );
      warn(null);
      await tester.pumpAndSettle();
      expect(find.textContaining('Studio Mac needs a plugin'), findsNothing);
    });

    testWidgets('can go back to the standard, and back again', (tester) async {
      final app = await _open(tester, page);
      await _tap(tester, 'Reset to default');
      expect(location(app).look, Access.ask);
      await _tap(tester, 'Undo');
      expect(location(app).look, Access.off);
    });
  });

  group('OpenClaw does not say which agent asks', () {
    const everybody = Borrower('server', null);

    void openServer(TestApp app) {
      app.lending.book.lend('server').ignore();
      app.lendingStore.history.add(
        const LendingRequest(
          borrower: everybody,
          action: LentAction.showNotice,
          detail: 'The door is open',
        ),
        LendingOutcome.done,
      );
    }

    testWidgets('so one decision holds for all its agents', (tester) async {
      final app = await _open(tester, const LendingSpot(), arrange: openServer);
      await _tap(tester, 'Other machines');
      expect(find.text('Pico'), findsNothing);
      await _tap(tester, 'All its agents');
      expect(find.textContaining('OpenClaw doesn’t say'), findsOneWidget);
      await _tap(tester, 'Location');
      await _tap(tester, 'Off');
      // What the gateway asks for is decided by these.
      final rules = app.lending.book.rulesOf(everybody);
      expect(rules[PhoneAbility.location].isOff, isTrue);
    });

    testWidgets('whichever agent the page was opened for', (tester) async {
      final app = await _open(
        tester,
        const LendingToSpot('server', 'main'),
        arrange: openServer,
      );
      expect(find.textContaining('The door is open'), findsOneWidget);
      await _tap(tester, 'Camera');
      await _tap(tester, 'Off');
      final book = app.lending.book;
      expect(book.agentsOf('server'), isEmpty);
      expect(book.rulesOf(everybody)[PhoneAbility.camera].isOff, isTrue);
      await tester.tapAt(const Offset(200, 20));
      await tester.pumpAndSettle();
      await _tap(tester, 'Reset to default');
      expect(book.rulesOf(everybody)[PhoneAbility.camera], AbilityAccess.ask);
    });

    testWidgets('and the history has one chip for it', (tester) async {
      await _open(
        tester,
        const LendingHistorySpot(),
        arrange: (app) {
          addHistory(app);
          openServer(app);
        },
      );
      await _tap(tester, 'Home server');
      expect(find.textContaining('Dentist'), findsNothing);
      expect(find.textContaining('The door is open'), findsOneWidget);
    });
  });

  testWidgets('who asks right now is shown, whatever is chosen', (
    tester,
  ) async {
    final app = await _open(tester, const LendingSpot());
    final cancel = CancelToken();
    final answer = app.addLending(cancel);
    await tester.pumpAndSettle();
    expect(find.textContaining('Vera on Studio Mac'), findsOneWidget);
    cancel.cancel();
    await answer;
  });

  testWidgets('a machine that is gone says so', (tester) async {
    await _open(tester, const LendingToSpot('nowhere', 'x'));
    expect(find.text('This machine is no longer connected'), findsOneWidget);
  });

  group('the history', () {
    testWidgets('is cleared only after asking', (tester) async {
      final app = await _open(
        tester,
        const LendingHistorySpot(),
        arrange: addHistory,
      );
      await _tap(tester, 'Clear');
      expect(await app.lending.history.read(), hasLength(5));
      await _tap(tester, 'Clear history');
      expect(await app.lending.history.read(), isEmpty);
      expect(find.text('Nothing yet'), findsOneWidget);
    });

    testWidgets('grows while it is open', (tester) async {
      final app = await _open(tester, const LendingHistorySpot());
      expect(find.text('Nothing yet'), findsOneWidget);
      addHistory(app);
      await tester.pumpAndSettle();
      expect(find.textContaining('Dentist'), findsOneWidget);
    });

    testWidgets('says why something failed', (tester) async {
      await _open(
        tester,
        const LendingHistorySpot(),
        arrange: (app) => app.lendingStore.history.add(
          const LendingRequest(borrower: vera, action: LentAction.takePicture),
          LendingOutcome.failed,
          problem: 'The camera is in use',
        ),
      );
      expect(find.textContaining('The camera is in use'), findsOneWidget);
    });

    testWidgets('can be about one agent', (tester) async {
      await _open(tester, const LendingHistorySpot(), arrange: addHistory);
      await tester.tap(find.widgetWithText(FcChip, 'Rune'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Dentist'), findsNothing);
    });
  });
}
