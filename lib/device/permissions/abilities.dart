import 'package:fc_native/fc_native.dart';
import 'package:fc_phone/fc_phone.dart';

/// What this phone and this edition of the app can do, from facts that cannot
/// change while the app runs.
Set<PhoneAbility> abilitiesOf(NativeInfo info, {required bool isAndroid}) => {
  PhoneAbility.calendar,
  if (!isAndroid) PhoneAbility.reminders,
  PhoneAbility.contacts,
  PhoneAbility.location,
  // Health Connect needs Android 9. Whether it is installed is asked when it
  // is used.
  if (!isAndroid || info.apiLevel >= 28) PhoneAbility.health,
  PhoneAbility.motion,
  PhoneAbility.photos,
  PhoneAbility.camera,
  // AlarmKit of fc_native needs iOS 26.1.
  if (isAndroid || _isAtLeast(info.osVersion, 26, 1)) PhoneAbility.alarms,
  if (isAndroid && info.flavor == 'full') PhoneAbility.notifications,
  PhoneAbility.notices,
  PhoneAbility.messages,
  PhoneAbility.clipboard,
  PhoneAbility.media,
  PhoneAbility.status,
  if (!isAndroid) PhoneAbility.shortcuts,
  // fc_native lists apps for whoever operates them.
  if (isAndroid && info.hasScreenControl) ...[
    PhoneAbility.apps,
    PhoneAbility.screen,
  ],
  if (info.hasSandbox) PhoneAbility.shell,
};

bool _isAtLeast(String version, int major, int minor) {
  final parts = version.split('.');
  final first = int.tryParse(parts.first.trim()) ?? 0;
  final second = parts.length > 1 ? int.tryParse(parts[1].trim()) ?? 0 : 0;
  return first > major || first == major && second >= minor;
}
