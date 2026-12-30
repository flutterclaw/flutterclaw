import 'dart:async';

import 'package:fc_native/testing.dart' show FakeNative;
import 'package:fc_phone/fc_phone.dart';
import 'package:fc_phone/testing.dart';
import 'package:flutter/widgets.dart' hide Shortcuts;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/camera/capture_show.dart';
import 'package:flutterclaw/device/everyday/planned_notices.dart';
import 'package:flutterclaw/device/permissions/device_permissions.dart';
import 'package:flutterclaw/device/permissions/permission_source.dart';
import 'package:flutterclaw/device/permissions/screen_presence.dart';
import 'package:flutterclaw/device/phone_on_device.dart';

PhoneOnDevice _phone(
  FakePhone parts,
  Set<PhoneAbility> abilities, {
  required DevicePermissions permissions,
  required ScreenPresence presence,
  required StreamController<void> changes,
  void Function()? explainScreen,
}) => PhoneOnDevice(
  facts: parts.facts,
  abilities: abilities,
  calendars: parts.calendars,
  reminders: parts.reminders,
  contacts: parts.contacts,
  locator: parts.locator,
  health: parts.health,
  motion: parts.motion,
  camera: parts.camera,
  photos: parts.photos,
  clock: parts.clock,
  notifications: parts.notifications,
  messages: parts.messages,
  clipboard: parts.clipboard,
  player: parts.player,
  doors: parts.doors,
  plannedNotices: PhonePlannedNotices(
    FakeNative().native,
    showsContent: () => true,
    hiddenText: (agent) => agent,
  ),
  apps: parts.apps,
  shortcuts: parts.shortcuts,
  screen: parts.screen,
  readings: () async => throw StateError('no sensor'),
  permissions: permissions,
  presence: presence,
  changes: changes,
  explainScreen: explainScreen ?? () => fail('nothing to explain'),
  stage: StageController(),
);

void main() {
  testWidgets('permissions and the screen are told through changes', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final parts = FakePhone(isAndroid: true);
    var state = PermissionState.notAsked;
    final changes = StreamController<void>.broadcast();
    late final DevicePermissions permissions;
    final presence = ScreenPresence(
      binding: tester.binding,
      onChange: () => changes.add(null),
      onReturn: () => unawaited(permissions.refresh()),
    );
    permissions = DevicePermissions(
      sources: {
        PhoneAbility.camera: CallbackPermissionSource(
          check: () async => state,
          request: () async => state = PermissionState.granted,
        ),
      },
      isOnScreen: () => presence.isOnScreen,
      onChange: () => changes.add(null),
    );
    final phone = _phone(
      parts,
      {PhoneAbility.camera, PhoneAbility.status},
      permissions: permissions,
      presence: presence,
      changes: changes,
    );
    var told = 0;
    final subscription = phone.changes.listen((_) => told++);

    await expectLater(
      phone.request(PhoneAbility.calendar),
      throwsA(isA<PhoneUnavailable>()),
    );
    await expectLater(phone.readings(), throwsA(isA<PhoneFailed>()));
    await phone.ensure(PhoneAbility.camera);
    await tester.pump();
    expect(phone.permission(PhoneAbility.camera), PermissionState.granted);
    expect(told, 1);

    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    expect(phone.isOnScreen, isFalse);
    expect(told, 2);

    // Back from the settings, where the permission was taken away.
    state = PermissionState.denied;
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(phone.permission(PhoneAbility.camera), PermissionState.denied);
    expect(told, 4);

    // Both answer with futures that the fake clock only moves on a pump.
    unawaited(subscription.cancel());
    final closed = phone.close();
    await tester.pump();
    await closed;
  });

  testWidgets(
    'an agent leads to the page of the app about other apps, and not to '
    'the settings of the phone',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      SwitchState? off = SwitchState.off;
      var opened = 0;
      var explained = 0;
      SwitchPermissionSource source() => SwitchPermissionSource(
        read: () async => off,
        open: () async => opened++,
      );
      final changes = StreamController<void>.broadcast();
      final presence = ScreenPresence(
        binding: tester.binding,
        onChange: () {},
        onReturn: () {},
      );
      final permissions = DevicePermissions(
        sources: {
          PhoneAbility.screen: source(),
          PhoneAbility.notifications: source(),
        },
        isOnScreen: () => true,
        onChange: () {},
      );
      await permissions.refresh();
      final phone = _phone(
        FakePhone(isAndroid: true),
        {PhoneAbility.screen, PhoneAbility.notifications},
        permissions: permissions,
        presence: presence,
        changes: changes,
        explainScreen: () => explained++,
      );
      final isOff = throwsA(
        isA<PhoneUnavailable>().having(
          (error) => error.obstacle,
          'obstacle',
          Obstacle.switchedOff,
        ),
      );

      await expectLater(phone.ensure(PhoneAbility.screen), isOff);
      expect((explained, opened), (1, 0));
      // The button on that page.
      await phone.request(PhoneAbility.screen);
      expect((explained, opened), (1, 1));
      // Nothing is said about other switches there.
      await expectLater(phone.ensure(PhoneAbility.notifications), isOff);
      expect((explained, opened), (1, 2));

      // Switched on a moment ago, and nobody has told the app.
      off = null;
      await phone.ensure(PhoneAbility.screen);
      expect((explained, opened), (1, 2));

      final closed = phone.close();
      await tester.pump();
      await closed;
    },
  );
}
