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
  readEvents(Ability.calendar),
  createEvent(Ability.calendar, isChange: true),
  changeEvent(Ability.calendar, isChange: true),

  readReminders(Ability.reminders),
  createReminder(Ability.reminders, isChange: true),
  changeReminder(Ability.reminders, isChange: true),
  completeReminder(Ability.reminders, isChange: true),

  searchContacts(Ability.contacts),
  createContact(Ability.contacts, isChange: true),

  locate(Ability.location),

  readHealth(Ability.health),
  logHealth(Ability.health, isChange: true),

  readMotion(Ability.motion),
  countSteps(Ability.motion),

  readPhotos(Ability.photos),
  takePicture(Ability.camera),
  film(Ability.camera),

  readAlarms(Ability.alarms),
  setAlarm(Ability.alarms, isChange: true),
  startTimer(Ability.alarms, isChange: true),
  cancelAlarm(Ability.alarms, isChange: true),

  readNotifications(Ability.notifications),
  openNotification(Ability.notifications, isChange: true),
  dismissNotification(Ability.notifications, isChange: true),
  answerNotification(Ability.notifications, isChange: true),

  showNotice(Ability.notices, isChange: true),
  readStatus(Ability.status),
  listApps(Ability.apps),

  runCommand(Ability.shell, isChange: true),
  readFile(Ability.shell, isChange: true),
  writeFile(Ability.shell, isChange: true),
  searchFiles(Ability.shell, isChange: true),
  manageProcess(Ability.shell, isChange: true);

  const LentAction(this.ability, {this.isChange = false});

  final Ability ability;

  /// Whether [AbilityAccess.change] decides about it. Whoever may use a shell
  /// may do anything in it, so there is nothing to tell apart.
  final bool isChange;
}
