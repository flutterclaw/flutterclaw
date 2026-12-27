import 'package:fc_hermes/fc_hermes.dart';

import '../../consent/borrower.dart';
import '../../consent/lending_rules.dart';
import '../../phone/ability.dart';
import '../../phone/personal.dart';
import '../../phone/phone.dart';

/// Stands for all calendars as long as the app may not read which there are.
///
/// The server gives an agent no calendar tool without a calendar, and without
/// the tool the user would never be asked for the permission.
const String allCalendars = 'all-calendars';

/// The server does not take more.
const int _maxCalendars = 128;
const int _maxIdLength = 256;

/// What an agent is told it may ask for. *Ask* and *on* look the same to it.
DeviceSharing sharingFrom(
  LendingRules rules, {
  required Phone phone,

  /// Null while the app may not read them.
  required List<PhoneCalendar>? calendars,
}) {
  bool isUsable(PhoneAbility ability) =>
      phone.abilities.contains(ability) &&
      phone.permission(ability) != PermissionState.denied;
  bool looks(PhoneAbility ability) =>
      isUsable(ability) && rules[ability].look != Access.off;
  bool changes(PhoneAbility ability) =>
      isUsable(ability) && rules[ability].change != Access.off;

  final mayWrite = changes(PhoneAbility.calendar);
  final health = phone.abilities.contains(PhoneAbility.health)
      ? phone.health
      : null;
  final metrics = rules.scope.healthMetrics;
  return DeviceSharing(
    deviceName: phone.facts.name.isEmpty ? phone.facts.model : phone.facts.name,
    grants: {
      if (looks(PhoneAbility.calendar)) DeviceGrant.readCalendar,
      if (mayWrite) DeviceGrant.writeCalendar,
      if (looks(PhoneAbility.reminders)) DeviceGrant.readReminders,
      if (changes(PhoneAbility.reminders)) DeviceGrant.writeReminders,
      if (looks(PhoneAbility.health)) DeviceGrant.readHealth,
      if (changes(PhoneAbility.health)) DeviceGrant.writeHealth,
      if (looks(PhoneAbility.location)) DeviceGrant.readLocation,
      if (looks(PhoneAbility.contacts)) DeviceGrant.readContacts,
      if (looks(PhoneAbility.alarms) || changes(PhoneAbility.alarms))
        DeviceGrant.manageAlarms,
    },
    calendars: looks(PhoneAbility.calendar) || mayWrite
        ? _calendars(rules.scope.calendarIds, calendars, mayWrite: mayWrite)
        : const [],
    readableHealth: looks(PhoneAbility.health)
        ? metrics.intersection(health!.readable)
        : const {},
    loggableHealth: changes(PhoneAbility.health)
        ? metrics.intersection(health!.loggable)
        : const {},
    contactFields: looks(PhoneAbility.contacts)
        ? rules.scope.contactFields
        : const {},
  );
}

List<SharedCalendar> _calendars(
  Set<String>? chosen,
  List<PhoneCalendar>? known, {
  required bool mayWrite,
}) {
  if (known == null) {
    return [
      if (chosen == null)
        SharedCalendar(
          id: allCalendars,
          title: 'All calendars',
          isWritable: mayWrite,
        )
      else
        for (final id in chosen.toList()..sort())
          SharedCalendar(id: id, title: 'Calendar', isWritable: mayWrite),
    ];
  }
  final shared =
      [
          for (final calendar in known)
            if ((chosen?.contains(calendar.id) ?? true) &&
                calendar.id.isNotEmpty &&
                calendar.id.length <= _maxIdLength)
              calendar,
        ]
        // Always in the same order, because another order looks like a change. If
        // there are too many, the ones that matter most stay.
        ..sort((a, b) {
          int rank(PhoneCalendar c) => c.isDefault ? 0 : (c.isWritable ? 1 : 2);
          final byRank = rank(a) - rank(b);
          return byRank != 0 ? byRank : a.id.compareTo(b.id);
        });
  return [
    for (final calendar in shared.take(_maxCalendars))
      SharedCalendar(
        id: calendar.id,
        title: calendar.title,
        isWritable: calendar.isWritable && mayWrite,
      ),
  ];
}

/// The calendars [asked] for that may be used now. Null for all of the phone.
Set<String>? calendarsFor(
  LendingRules rules,
  DeviceSharing sharing, [
  Iterable<String>? asked,
]) {
  final announced = {for (final calendar in sharing.calendars) calendar.id};
  var allowed = rules.scope.calendarIds;
  if (!announced.contains(allCalendars)) {
    allowed = allowed?.intersection(announced) ?? announced;
  }
  if (asked == null || asked.contains(allCalendars)) return allowed;
  return allowed?.intersection(asked.toSet()) ?? asked.toSet();
}
