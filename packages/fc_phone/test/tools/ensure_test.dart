import 'package:fc_phone/fc_phone.dart';
import 'package:fc_phone/testing.dart';
import 'package:test/test.dart';

/// A permission behind a switch in the settings, before an agent uses it.
void main() {
  late FakePhone phone;

  setUp(() {
    phone = FakePhone(isAndroid: true)
      ..setPermission(PhoneAbility.screen, PermissionState.notAsked)
      ..switches[PhoneAbility.screen] = SwitchState.off;
    addTearDown(phone.dispose);
  });

  Matcher unavailable(Obstacle obstacle, String text) => throwsA(
    isA<PhoneUnavailable>()
        .having((error) => error.obstacle, 'obstacle', obstacle)
        .having((error) => error.message, 'message', contains(text)),
  );

  test('a page opens and the agent hears that it can try again', () async {
    await expectLater(
      phone.ensure(PhoneAbility.screen),
      unavailable(Obstacle.switchedOff, 'try again when'),
    );
    // The app may explain it first, so it does not ask the system at once.
    expect(phone.shownWays, [PhoneAbility.screen]);
    expect(phone.requested, isEmpty);
  });

  test('a locked switch is explained', () async {
    phone.switches[PhoneAbility.screen] = SwitchState.locked;
    await expectLater(
      phone.ensure(PhoneAbility.screen),
      unavailable(Obstacle.switchedOff, 'Allow restricted settings'),
    );
  });

  test('no page opens while nobody looks', () async {
    phone.isOnScreen = false;
    await expectLater(
      phone.ensure(PhoneAbility.screen),
      unavailable(Obstacle.needsScreen, 'under Accessibility'),
    );
    expect(phone.shownWays, isEmpty);
  });

  test('what the phone blocks says so', () async {
    phone
      ..switches[PhoneAbility.screen] = SwitchState.blocked
      ..setPermission(PhoneAbility.screen, PermissionState.denied);
    await expectLater(
      phone.ensure(PhoneAbility.screen),
      unavailable(Obstacle.notAllowed, 'Advanced Protection'),
    );
  });
}
