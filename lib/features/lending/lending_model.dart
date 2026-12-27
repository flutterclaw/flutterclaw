import 'package:fc_client/fc_client.dart' show MachineKind;
import 'package:fc_phone/fc_phone.dart';

/// What agents can do with a phone, by the program they run on. More than this
/// neither program has a tool for, whatever the phone can do.
const Map<MachineKind, Set<LentAction>> _tools = {
  MachineKind.hermes: {
    LentAction.readEvents,
    LentAction.createEvent,
    LentAction.readReminders,
    LentAction.createReminder,
    LentAction.changeReminder,
    LentAction.completeReminder,
    LentAction.searchContacts,
    LentAction.locate,
    LentAction.readHealth,
    LentAction.logHealth,
    LentAction.readAlarms,
    LentAction.setAlarm,
    LentAction.startTimer,
    LentAction.cancelAlarm,
    LentAction.runCommand,
    LentAction.readFile,
    LentAction.writeFile,
    LentAction.searchFiles,
    LentAction.manageProcess,
  },
  MachineKind.openClaw: {
    LentAction.readEvents,
    LentAction.createEvent,
    LentAction.readReminders,
    LentAction.createReminder,
    LentAction.searchContacts,
    LentAction.createContact,
    LentAction.locate,
    LentAction.readMotion,
    LentAction.countSteps,
    LentAction.readPhotos,
    LentAction.takePicture,
    LentAction.film,
    LentAction.readNotifications,
    LentAction.openNotification,
    LentAction.dismissNotification,
    LentAction.answerNotification,
    LentAction.showNotice,
    LentAction.readStatus,
    LentAction.listApps,
    LentAction.runCommand,
  },
};

/// What the agents of a kind of machine can use on a phone at all.
extension Usable on MachineKind {
  Set<LentAction> get tools => _tools[this] ?? const {};

  /// The abilities [onThisPhone] that such an agent has anything to do with.
  List<PhoneAbility> lendable(Set<PhoneAbility> onThisPhone) => [
    for (final ability in PhoneAbility.values)
      if (onThisPhone.contains(ability) &&
          (canLook(ability) || canChange(ability)))
        ability,
  ];

  /// Whether there is something to see of [ability], and so something to
  /// decide.
  bool canLook(PhoneAbility ability) =>
      tools.any((action) => action.ability == ability && !action.isChange);

  bool canChange(PhoneAbility ability) =>
      tools.any((action) => action.ability == ability && action.isChange);

  /// Whether an agent with [access] cannot use [ability] at all.
  bool isOffFor(PhoneAbility ability, AbilityAccess access) =>
      (!canLook(ability) || access.look == Access.off) &&
      (!canChange(ability) || access.change == Access.off);

  /// [now] after the user chose [next]. Where there is only something to see,
  /// or only something to change, the choice is about the ability as a whole.
  AbilityAccess choose(
    Access next, {
    required AbilityAccess now,
    required PhoneAbility ability,
    required bool isChange,
  }) => AbilityAccess(
    look: !isChange || !canLook(ability) ? next : now.look,
    change: isChange || !canChange(ability) ? next : now.change,
  );

  /// How many of [abilities] an agent uses on its own, and how many it asks
  /// for.
  ({int on, int ask}) summarize(
    LendingRules rules,
    Iterable<PhoneAbility> abilities,
  ) {
    var on = 0;
    var ask = 0;
    for (final ability in abilities) {
      if (_harmless.contains(ability)) continue;
      final access = rules[ability];
      final kinds = [
        if (canLook(ability)) access.look,
        if (canChange(ability)) access.change,
      ];
      if (kinds.contains(Access.on)) {
        on++;
      } else if (kinds.contains(Access.ask)) {
        ask++;
      }
    }
    return (on: on, ask: ask);
  }
}

/// Telling the user something and reading the battery give nothing away, so a
/// summary of what an agent may do does not count them.
const Set<PhoneAbility> _harmless = {PhoneAbility.notices, PhoneAbility.status};

/// Whether two sets of rules allow the same.
bool allowsTheSame(LendingRules a, LendingRules b) {
  bool same<T>(Set<T>? x, Set<T>? y) => x == null || y == null
      ? x == y
      : x.length == y.length && x.containsAll(y);
  return PhoneAbility.values.every((ability) => a[ability] == b[ability]) &&
      same(a.scope.calendarIds, b.scope.calendarIds) &&
      same(a.scope.contactFields, b.scope.contactFields) &&
      same(a.scope.healthMetrics, b.scope.healthMetrics) &&
      a.scope.isPlacePrecise == b.scope.isPlacePrecise;
}

/// What has to happen before an access becomes [next].
({bool warns, bool asksSystem}) stepsTo(
  Access next, {
  required Access current,
  required PhoneAbility ability,
  required PermissionState permission,
}) => (
  // Somebody who never asks can do a great deal with these two.
  warns:
      next == Access.on &&
      current != Access.on &&
      (ability == PhoneAbility.shell || ability == PhoneAbility.screen),
  // The system is asked only when the user turns something on.
  asksSystem:
      current == Access.off &&
      next != Access.off &&
      permission == PermissionState.notAsked,
);

extension ScopeChanges on LendingScope {
  LendingScope withCalendars(Set<String>? ids) => _with(() => ids);

  LendingScope withMetric(HealthMetric metric, bool isChosen) => _with(
    null,
    metrics: isChosen
        ? {...healthMetrics, metric}
        : ({...healthMetrics}..remove(metric)),
  );

  LendingScope withContactField(ContactField field, bool isChosen) => _with(
    null,
    fields: isChosen
        ? {...contactFields, field}
        : ({...contactFields}..remove(field)),
  );

  LendingScope withPrecisePlace(bool isPrecise) =>
      _with(null, isPrecise: isPrecise);

  // Null is a choice of its own for the calendars.
  LendingScope _with(
    Set<String>? Function()? calendars, {
    Set<ContactField>? fields,
    Set<HealthMetric>? metrics,
    bool? isPrecise,
  }) => LendingScope(
    calendarIds: calendars == null ? calendarIds : calendars(),
    contactFields: fields ?? contactFields,
    healthMetrics: metrics ?? healthMetrics,
    isPlacePrecise: isPrecise ?? isPlacePrecise,
  );
}
