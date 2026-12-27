import 'package:fc_openclaw/fc_openclaw.dart' show PermissionStatus;

import '../../consent/lending_rules.dart';
import '../../phone/ability.dart';
import '../../phone/phone.dart';

/// The names the official apps have for the permission of [ability].
List<String> permissionNamesOf(
  PhoneAbility ability, {
  required bool isAndroid,
}) => switch (ability) {
  PhoneAbility.camera => const ['camera'],
  PhoneAbility.location => const ['location'],
  PhoneAbility.photos => const ['photos'],
  PhoneAbility.motion => const ['motion'],
  PhoneAbility.contacts when isAndroid => const [
    'contactsRead',
    'contactsWrite',
  ],
  PhoneAbility.contacts => const ['contacts'],
  PhoneAbility.calendar when isAndroid => const [
    'calendarRead',
    'calendarWrite',
  ],
  PhoneAbility.calendar => const ['calendar'],
  PhoneAbility.reminders when !isAndroid => const ['reminders'],
  PhoneAbility.notices when isAndroid => const ['notifications'],
  PhoneAbility.notifications when isAndroid => const ['notificationListener'],
  _ => const [],
};

/// The permissions of the system, as far as they matter for what [rules] lend.
Map<String, bool> nodePermissions(Phone phone, LendingRules rules) {
  final isAndroid = phone.facts.isAndroid;
  return {
    for (final ability in _lent(phone, rules)) ...{
      for (final name in permissionNamesOf(ability, isAndroid: isAndroid))
        name: _isGranted(phone, ability),
      if (ability == PhoneAbility.location && isAndroid)
        'locationPrecise':
            phone.permission(ability) == PermissionState.granted &&
            rules.scope.isPlacePrecise,
    },
  };
}

/// The same in the words of `device.permissions`, which has one name for
/// reading and writing.
Map<String, PermissionStatus> permissionStatuses(
  Phone phone,
  LendingRules rules,
) => {
  for (final ability in _lent(phone, rules))
    if (permissionNamesOf(ability, isAndroid: true) case [final name, ...])
      name.replaceFirst('Read', ''): (
        isGranted: _isGranted(phone, ability),
        canAsk: phone.permission(ability) == PermissionState.notAsked,
      ),
};

Iterable<PhoneAbility> _lent(Phone phone, LendingRules rules) => PhoneAbility
    .values
    .where((a) => phone.abilities.contains(a) && !rules[a].isOff);

bool _isGranted(Phone phone, PhoneAbility ability) =>
    switch (phone.permission(ability)) {
      PermissionState.granted || PermissionState.limited => true,
      PermissionState.notAsked || PermissionState.denied => false,
    };
