import 'package:fc_native/fc_native.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:logging/logging.dart';

final _log = Logger('phone.abilities');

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
  if (isAndroid) PhoneAbility.apps,
  if (isAndroid && info.hasScreenControl) PhoneAbility.screen,
  if (info.hasSandbox) PhoneAbility.shell,
};

/// What this very device lacks although its system has it: an iPad keeps no
/// health data before iPadOS 17, and not every one notices how it is moved.
/// Without this an agent and the settings would offer what can never work.
Future<Set<PhoneAbility>> lackingHere({
  required bool isAndroid,
  required NativeDevice device,
  required Future<bool> Function() hasHealth,
}) async {
  if (isAndroid) return const {};
  final (health, motion) = await (
    _orTrue(hasHealth),
    _orTrue(
      () async =>
          await device.motionPermission() != DevicePermission.unsupported,
    ),
  ).wait;
  return {if (!health) PhoneAbility.health, if (!motion) PhoneAbility.motion};
}

/// A device that does not say is asked again when the ability is used.
Future<bool> _orTrue(Future<bool> Function() ask) async {
  try {
    return await ask().timeout(const Duration(seconds: 2));
  } on Exception catch (error) {
    _log.warning('what is missing here: ${error.runtimeType}');
    return true;
  }
}

bool _isAtLeast(String version, int major, int minor) {
  final parts = version.split('.');
  final first = int.tryParse(parts.first.trim()) ?? 0;
  final second = parts.length > 1 ? int.tryParse(parts[1].trim()) ?? 0 : 0;
  return first > major || first == major && second >= minor;
}
