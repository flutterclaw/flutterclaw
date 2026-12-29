import 'package:fc_design/fc_design.dart' show DesignLanguage;
import 'package:fc_phone/fc_phone.dart' hide Place;
import 'package:flutter/widgets.dart' show Size;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/state/screen_waking.dart';
import 'package:flutterclaw/local/this_phone.dart';

import '../../support/app_harness.dart';

const _page = Place(
  covers: [
    SettingsCover([OtherAppsSpot()]),
  ],
);
const _tall = FcLook(DesignLanguage.material, size: Size(412, 2600));

void _allow(TestApp app, List<(String scope, String? routine)> all) {
  app.phone.apps.installed.add(const PhoneApp(id: 'com.chat', name: 'Chat'));
  app.thisPhone.agents.rules.value = [
    for (final (index, (scope, routine)) in all.indexed)
      ApprovalRule(
        id: 'r$index',
        agentId: app.thisPhone.agents.all.value.first.id,
        routineId: routine,
        toolName: 'screen',
        scope: scope,
        label: '',
        createdAt: DateTime.utc(2026),
      ),
  ];
}

Future<void> _tap(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text).last);
  await tester.pumpAndSettle();
  await tester.tap(find.text(text).last);
  await tester.pumpAndSettle();
}

void main() {
  void off(TestApp app, [SwitchState why = SwitchState.off]) => app.phone
    ..switches[PhoneAbility.screen] = why
    ..setPermission(PhoneAbility.screen, PermissionState.notAsked);

  testWidgets('says the steps and opens the settings', (tester) async {
    final app = TestApp()..fillWithSamples();
    off(app);
    await app.pump(tester, at: _page, look: _tall);
    expect(find.text('Not turned on yet'), findsOneWidget);
    expect(find.textContaining('Allow restricted settings'), findsNothing);
    await _tap(tester, 'Open the settings');
    expect(app.phone.requested, [PhoneAbility.screen]);
    app.phone.setPermission(PhoneAbility.screen, PermissionState.granted);
    await tester.pumpAndSettle();
    expect(find.text('Agents can use other apps'), findsOneWidget);
  });

  testWidgets('says the way around a switch that is grey', (tester) async {
    final app = TestApp()..fillWithSamples();
    off(app, SwitchState.locked);
    await app.pump(tester, at: _page, look: _tall);
    expect(find.textContaining('Allow restricted settings'), findsOneWidget);
  });

  testWidgets('has no button that leads nowhere', (tester) async {
    final app = TestApp()..fillWithSamples();
    off(app, SwitchState.blocked);
    await app.pump(tester, at: _page, look: _tall);
    expect(find.textContaining('Advanced Protection'), findsOneWidget);
    expect(find.text('Open the settings'), findsNothing);
  });

  testWidgets('shows what is allowed and takes it back', (tester) async {
    final app = TestApp()..fillWithSamples();
    _allow(app, [
      ('open_app com.chat', null),
      ('send com.chat Vera Lind', null),
      ('open_app com.gone', 'x'),
    ]);
    await app.pump(tester, at: _page, look: _tall);
    expect(find.text('Chat'), findsOneWidget);
    expect(find.text('Write to Vera Lind in Chat'), findsOneWidget);
    expect(find.text('com.gone'), findsOneWidget);
    await _tap(tester, 'Remove');
    expect([
      for (final rule in app.thisPhone.agents.rules.value) rule.scope,
    ], isNot(contains('open_app com.gone')));
  });

  testWidgets('tries it in a new chat', (tester) async {
    final app = TestApp()..fillWithSamples();
    await app.pump(tester, at: _page, look: _tall);
    await _tap(tester, 'Try it');
    expect(app.navigator.place.covers, isEmpty);
    expect(find.textContaining('Open the clock app'), findsWidgets);
  });

  testWidgets('wakes the screen of a phone that is always there, if asked to', (
    tester,
  ) async {
    final app = TestApp()..fillWithSamples();
    await app.pump(tester, at: _page, look: _tall);
    expect(ScreenWaking.isOn(app.thisPhone, app.preferences), isFalse);
    await _tap(tester, 'Wake the screen');
    expect(ScreenWaking.isOn(app.thisPhone, app.preferences), isTrue);
    await app.thisPhone.settings.set('energy.mode', 'charging');
    await tester.pumpAndSettle();
    expect(find.textContaining('Only a phone that answers'), findsOneWidget);
    expect(ScreenWaking.isOn(app.thisPhone, app.preferences), isFalse);
  });

  testWidgets('the edition of the store says where the other one is', (
    tester,
  ) async {
    final app = TestApp(isFromStore: true)..fillWithSamples();
    await app.pump(
      tester,
      at: const Place(
        covers: [
          SettingsCover([LendingSpot()]),
        ],
      ),
      look: _tall,
    );
    await _tap(tester, 'Use other apps');
    expect(find.textContaining('Google Play doesn’t allow'), findsOneWidget);
    expect(find.text('Wake the screen'), findsNothing);
    await _tap(tester, 'See the edition on GitHub');
    expect(
      app.outside.calls.single,
      contains('github.com/flutterclaw/flutterclaw/releases'),
    );
  });

  for (final look in AppLooks.all) {
    for (final state in ['on', 'off', 'store']) {
      testWidgets('$state, ${look.name}', (tester) async {
        final app = TestApp(isFromStore: state == 'store')..fillWithSamples();
        if (state == 'off') off(app, SwitchState.locked);
        if (state == 'on') {
          _allow(app, [
            ('open_app com.chat', null),
            ('send com.chat Vera Lind', null),
          ]);
        }
        await app.pump(tester, at: _page, look: look, picture: true);
        expect(tester.takeException(), isNull);
        await tester.shoot('lending/apps $state ${look.name}');
      });
    }
  }
}
