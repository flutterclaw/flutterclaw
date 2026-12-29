import 'package:fc_native/fc_native.dart';
import 'package:fc_phone/fc_phone.dart';

import 'permission_source.dart';
import 'plugin_permissions.dart';
import 'status_mapping.dart';

/// Where each permission of [abilities] comes from. Abilities without an entry
/// have no permission of the system.
///
/// Each has one source, the one whose calls do the work afterwards, so that a
/// check and the work never disagree. Health brings its own.
Map<PhoneAbility, PermissionSource> systemSources({
  required Set<PhoneAbility> abilities,
  required bool isAndroid,
  required Native native,
  required PluginPermissions plugins,
  required PermissionSource health,
}) {
  final all = <PhoneAbility, PermissionSource>{
    PhoneAbility.calendar: _source(
      (ask) async => calendarState(await plugins.calendar(ask: ask)),
    ),
    PhoneAbility.reminders: CallbackPermissionSource(
      check: () async => nativeState(await native.device.remindersPermission()),
      request: () async => nativeState(await native.device.requestReminders()),
    ),
    PhoneAbility.contacts: _source(
      (ask) async =>
          contactsState(await plugins.contacts(ask: ask), isAnswer: ask),
    ),
    PhoneAbility.location: _source((ask) async {
      final permission = await plugins.location(ask: ask);
      final state = locationState(
        permission,
        isAnswer: ask,
        isApproximate: false,
      );
      if (state != PermissionState.granted) return state;
      return locationState(
        permission,
        isAnswer: ask,
        isApproximate: await plugins.isLocationApproximate(),
      );
    }),
    PhoneAbility.health: health,
    PhoneAbility.motion: CallbackPermissionSource(
      check: () async => nativeState(await native.device.motionPermission()),
      request: () async => nativeState(await native.device.requestMotion()),
    ),
    // fc_native knows whether this build may look through the library; where it
    // may not, the answer is `unsupported` and picking still works.
    PhoneAbility.photos: CallbackPermissionSource(
      check: () async => nativeState(await native.device.photosPermission()),
      request: () async => nativeState(await native.device.requestPhotos()),
    ),
    PhoneAbility.camera: _source(
      (ask) async => cameraState(
        await plugins.camera(ask: ask),
        isAnswer: ask,
        isAndroid: isAndroid,
      ),
    ),
    // AlarmKit asks; Android hands alarms to the clock app without asking.
    PhoneAbility.alarms: CallbackPermissionSource(
      check: () async => nativeState((await native.device.clock()).permission),
      request: () async => nativeState(await native.device.requestClock()),
    ),
    PhoneAbility.notices: CallbackPermissionSource(
      check: () async => noticeState(await native.notices.permission()),
      request: () async =>
          noticeState(await native.notices.requestPermission()),
    ),
    PhoneAbility.notifications: SwitchPermissionSource(
      read: () async => switch (await native.posted.access()) {
        PostedAccess.on => null,
        PostedAccess.off => SwitchState.off,
        PostedAccess.restricted => SwitchState.locked,
        PostedAccess.unsupported => SwitchState.blocked,
      },
      open: native.posted.openAccessSettings,
    ),
    PhoneAbility.screen: SwitchPermissionSource(
      read: () async => switch (await native.screen.access()) {
        ScreenAccess.on => null,
        ScreenAccess.off => SwitchState.off,
        ScreenAccess.restricted => SwitchState.locked,
        ScreenAccess.blocked || ScreenAccess.unsupported => SwitchState.blocked,
      },
      open: native.screen.openAccessSettings,
    ),
  };
  return {
    for (final MapEntry(:key, :value) in all.entries)
      if (abilities.contains(key)) key: value,
  };
}

PermissionSource _source(Future<PermissionState> Function(bool ask) read) =>
    CallbackPermissionSource(
      check: () => read(false),
      request: () => read(true),
    );
