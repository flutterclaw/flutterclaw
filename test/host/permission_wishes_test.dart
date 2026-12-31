import 'package:fc_client/fc_client.dart' show LiveValue;
import 'package:fc_native/fc_native.dart' show NativeStatus;
import 'package:fc_native/testing.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:fc_phone/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/state/preferences.dart';
import 'package:flutterclaw/host/permission_wishes.dart';

void main() {
  test(
    'asks for what was wanted as soon as the app is on the screen',
    () async {
      final phone = FakePhone()
        ..setPermission(PhoneAbility.calendar, PermissionState.notAsked);
      addTearDown(phone.dispose);
      final preferences = Preferences.inMemory();
      final system = FakeSystem();
      NativeStatus seen({required bool isForeground}) {
        final now = system.state;
        return NativeStatus(
          isForeground: isForeground,
          isLowPowerMode: now.isLowPowerMode,
          thermal: now.thermal,
          transport: now.transport,
          isOnline: now.isOnline,
          isProven: now.isProven,
          isMetered: now.isMetered,
          isConstrained: now.isConstrained,
          hasVpn: now.hasVpn,
          localAddresses: now.localAddresses,
          timeZone: now.timeZone,
          locale: now.locale,
        );
      }

      final status = LiveValue<NativeStatus?>(seen(isForeground: false));
      final told = <PhoneAbility>[];
      final wishes = PermissionWishes(
        phone: phone,
        preferences: preferences,
        status: status,
        tell: told.add,
        takeBack: () {},
      );
      addTearDown(wishes.close);

      wishes.add(PhoneAbility.calendar);
      expect(told, [PhoneAbility.calendar]);
      expect(phone.requested, isEmpty);

      status.value = seen(isForeground: true);
      await pumpEventQueue();
      expect(phone.requested, [PhoneAbility.calendar]);
    },
  );
}
