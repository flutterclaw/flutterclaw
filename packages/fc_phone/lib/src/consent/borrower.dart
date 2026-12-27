import 'package:meta/meta.dart';

import '../phone/ability.dart';

/// An agent on another machine that uses this phone.
@immutable
final class Borrower {
  const Borrower(this.machineId, this.agentId);

  final String machineId;

  /// Null for a machine that does not say which of its agents asks.
  final String? agentId;

  @override
  bool operator ==(Object other) =>
      other is Borrower &&
      other.machineId == machineId &&
      other.agentId == agentId;

  @override
  int get hashCode => Object.hash(machineId, agentId);

  @override
  String toString() => 'Borrower($machineId, $agentId)';
}

enum Access {
  /// The agent does not even learn that the phone could.
  off,

  /// The user decides every time.
  ask,
  on,
}

/// The decision about one ability: looking at something is not changing it.
@immutable
final class AbilityAccess {
  const AbilityAccess({this.look = Access.off, this.change = Access.off});

  static const AbilityAccess off = AbilityAccess();
  static const AbilityAccess ask = AbilityAccess(
    look: Access.ask,
    change: Access.ask,
  );

  final Access look;
  final Access change;

  bool get isOff => look == Access.off && change == Access.off;

  @override
  bool operator ==(Object other) =>
      other is AbilityAccess && other.look == look && other.change == change;

  @override
  int get hashCode => Object.hash(look, change);
}

/// Something an agent of another machine does with this phone. The app has
/// words for each, for the card that asks and for the history.
enum LentAction {
  readEvents(PhoneAbility.calendar),
  createEvent(PhoneAbility.calendar, isChange: true),
  changeEvent(PhoneAbility.calendar, isChange: true),

  readReminders(PhoneAbility.reminders),
  createReminder(PhoneAbility.reminders, isChange: true),
  changeReminder(PhoneAbility.reminders, isChange: true),
  completeReminder(PhoneAbility.reminders, isChange: true),

  searchContacts(PhoneAbility.contacts),
  createContact(PhoneAbility.contacts, isChange: true),

  locate(PhoneAbility.location),

  readHealth(PhoneAbility.health),
  logHealth(PhoneAbility.health, isChange: true),

  readMotion(PhoneAbility.motion),
  countSteps(PhoneAbility.motion),

  readPhotos(PhoneAbility.photos),
  takePicture(PhoneAbility.camera),
  film(PhoneAbility.camera),

  readAlarms(PhoneAbility.alarms),
  setAlarm(PhoneAbility.alarms, isChange: true),
  startTimer(PhoneAbility.alarms, isChange: true),
  cancelAlarm(PhoneAbility.alarms, isChange: true),

  readNotifications(PhoneAbility.notifications),
  openNotification(PhoneAbility.notifications, isChange: true),
  dismissNotification(PhoneAbility.notifications, isChange: true),
  answerNotification(PhoneAbility.notifications, isChange: true),

  showNotice(PhoneAbility.notices, isChange: true),
  readStatus(PhoneAbility.status),
  listApps(PhoneAbility.apps),

  runCommand(PhoneAbility.shell, isChange: true),
  readFile(PhoneAbility.shell, isChange: true),
  writeFile(PhoneAbility.shell, isChange: true),
  searchFiles(PhoneAbility.shell, isChange: true),
  manageProcess(PhoneAbility.shell, isChange: true);

  const LentAction(this.ability, {this.isChange = false});

  final PhoneAbility ability;

  /// Whether [AbilityAccess.change] decides about it. Whoever may use a shell
  /// may do anything in it, so there is nothing to tell apart.
  final bool isChange;
}
