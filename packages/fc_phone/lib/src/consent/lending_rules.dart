import 'package:fc_hermes/fc_hermes.dart' show ContactField, HealthMetric;
import 'package:meta/meta.dart';

import '../phone/ability.dart';
import 'borrower.dart';

/// What one agent of another machine may do with this phone.
@immutable
final class LendingRules {
  const LendingRules({
    this.abilities = const {},
    this.scope = const LendingScope(),
  });

  /// What holds when the user begins to lend the phone to a machine: every
  /// question comes up once, at the moment something is needed.
  static const LendingRules initial = LendingRules(
    abilities: {
      PhoneAbility.calendar: AbilityAccess.ask,
      PhoneAbility.reminders: AbilityAccess.ask,
      PhoneAbility.contacts: AbilityAccess.ask,
      PhoneAbility.location: AbilityAccess.ask,
      PhoneAbility.health: AbilityAccess.ask,
      PhoneAbility.motion: AbilityAccess.ask,
      PhoneAbility.photos: AbilityAccess.ask,
      PhoneAbility.camera: AbilityAccess.ask,
      PhoneAbility.alarms: AbilityAccess.ask,
      PhoneAbility.notifications: AbilityAccess.ask,
      PhoneAbility.apps: AbilityAccess.ask,
      PhoneAbility.notices: AbilityAccess(change: Access.on),
      PhoneAbility.status: AbilityAccess(look: Access.on),
    },
  );

  /// Abilities that are missing are off.
  final Map<PhoneAbility, AbilityAccess> abilities;
  final LendingScope scope;

  AbilityAccess operator [](PhoneAbility ability) =>
      abilities[ability] ?? AbilityAccess.off;

  Access accessTo(LentAction action) =>
      action.isChange ? this[action.ability].change : this[action.ability].look;

  LendingRules withAccess(PhoneAbility ability, AbilityAccess access) =>
      LendingRules(abilities: {...abilities, ability: access}, scope: scope);

  LendingRules withScope(LendingScope scope) =>
      LendingRules(abilities: abilities, scope: scope);
}

/// Which part of the personal data is meant.
@immutable
final class LendingScope {
  const LendingScope({
    this.calendarIds,
    this.contactFields = const {ContactField.phone, ContactField.email},
    this.healthMetrics = const {},
    this.isPlacePrecise = true,
  });

  /// Null for all, also those that are added later.
  final Set<String>? calendarIds;
  final Set<ContactField> contactFields;

  /// The user chooses them one by one; none until then.
  final Set<HealthMetric> healthMetrics;
  final bool isPlacePrecise;
}

/// The decisions of the user, kept on disk.
abstract interface class LendingBook {
  /// Whether the user lends this phone to [machineId] at all.
  bool isLent(String machineId);

  /// Begins with [LendingRules.initial] the first time, and with the earlier
  /// decisions after that.
  Future<void> lend(String machineId);

  /// Ends it at once. The decisions are kept.
  Future<void> takeBack(String machineId);

  /// What an agent may do. The rules of the machine when the user has decided
  /// nothing about this agent.
  LendingRules rulesOf(Borrower borrower);

  /// Agents the user has decided something about.
  Set<String> agentsOf(String machineId);

  Future<void> setRules(Borrower borrower, LendingRules rules);

  /// Emits the id of a machine after every change. Broadcast.
  Stream<String> get changes;

  /// All machines that something is kept of, also those that borrow nothing.
  Set<String> get machines;

  /// Forgets the decisions and the history of [machineId]. It stays one of
  /// [machines] until [endForgetting], because what its agents have elsewhere
  /// is deleted in between.
  Future<void> beginToForget(String machineId);

  Future<void> endForgetting(String machineId);
}
