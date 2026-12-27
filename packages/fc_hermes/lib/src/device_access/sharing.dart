import 'package:fc_core/fc_core.dart';

/// What an agent may do on this phone.
enum DeviceGrant {
  readCalendar('calendar.read'),
  writeCalendar('calendar.write'),
  readReminders('reminders.read'),
  writeReminders('reminders.write'),
  readHealth('health.read'),
  writeHealth('health.write'),
  readLocation('location.read'),
  readContacts('contacts.read'),
  manageAlarms('alarms.manage');

  const DeviceGrant(this.wireName);

  final String wireName;
}

enum ContactField { phone, email, birthday, address }

/// Health categories. The unit is the one of [DeviceOperation] `health.log`.
enum HealthMetric {
  weight('weight', unit: 'kg', canLog: true),
  bodyFat('body_fat', unit: '%', canLog: true),
  dietaryEnergy('dietary_energy', unit: 'kcal', canLog: true),
  protein('protein', unit: 'g', canLog: true),
  carbohydrates('carbohydrates', unit: 'g', canLog: true),
  fat('fat', unit: 'g', canLog: true),
  sugar('sugar', unit: 'g', canLog: true),
  fiber('fiber', unit: 'g', canLog: true),
  sodium('sodium', unit: 'mg', canLog: true),
  caffeine('caffeine', unit: 'mg', canLog: true),
  water('water', unit: 'mL', canLog: true),
  mindfulMinutes('mindful_minutes', unit: 'min', canLog: true),
  steps('steps'),
  walkingRunningDistance('walking_running_distance'),
  cyclingDistance('cycling_distance'),
  flightsClimbed('flights_climbed'),
  activeEnergy('active_energy'),
  restingEnergy('resting_energy'),
  exerciseMinutes('exercise_minutes'),
  standMinutes('stand_minutes'),
  heartRate('heart_rate'),
  restingHeartRate('resting_heart_rate'),
  walkingHeartRate('walking_heart_rate'),
  heartRateVariability('heart_rate_variability'),
  vo2Max('vo2_max'),
  respiratoryRate('respiratory_rate'),
  bloodOxygen('blood_oxygen'),
  bloodPressure('blood_pressure'),
  bloodGlucose('blood_glucose'),
  wristTemperature('wrist_temperature'),
  leanBodyMass('lean_body_mass'),
  bodyMassIndex('body_mass_index'),
  height('height'),
  sleep('sleep'),
  workouts('workouts');

  const HealthMetric(this.wireName, {this.unit, this.canLog = false});

  final String wireName;

  /// The fixed unit of an entry to log; null for categories only read.
  final String? unit;
  final bool canLog;

  static HealthMetric? byName(String name) {
    for (final metric in values) {
      if (metric.wireName == name) return metric;
    }
    return null;
  }
}

/// A calendar the user shares.
final class SharedCalendar {
  const SharedCalendar({
    required this.id,
    required this.title,
    this.isWritable = false,
  });

  final String id;
  final String title;
  final bool isWritable;
}

/// Everything one agent gets from this phone.
///
/// Tell the server about every change, also when the system withdraws a
/// permission: the agent then stops asking at once instead of waiting.
final class DeviceSharing {
  const DeviceSharing({
    required this.deviceName,
    this.grants = const {},
    this.calendars = const [],
    this.readableHealth = const {},
    this.loggableHealth = const {},
    this.contactFields = const {},
  });

  /// Shown to the agent. At most 128 characters.
  final String deviceName;
  final Set<DeviceGrant> grants;
  final List<SharedCalendar> calendars;
  final Set<HealthMetric> readableHealth;
  final Set<HealthMetric> loggableHealth;
  final Set<ContactField> contactFields;

  /// [grants] without those that share nothing, which the server drops
  /// silently.
  Set<DeviceGrant> get effectiveGrants => {
    for (final grant in grants)
      if (switch (grant) {
        DeviceGrant.readCalendar ||
        DeviceGrant.writeCalendar => calendars.isNotEmpty,
        DeviceGrant.readHealth => readableHealth.isNotEmpty,
        DeviceGrant.writeHealth => loggableHealth.any((m) => m.canLog),
        DeviceGrant.readContacts => contactFields.isNotEmpty,
        _ => true,
      })
        grant,
  };

  /// The part of this that [other] allows too.
  DeviceSharing limitedTo(DeviceSharing other) {
    final writable = {
      for (final calendar in other.calendars) calendar.id: calendar.isWritable,
    };
    return DeviceSharing(
      deviceName: other.deviceName,
      grants: effectiveGrants.intersection(other.effectiveGrants),
      calendars: [
        for (final calendar in calendars)
          if (writable[calendar.id] case final bool isWritable)
            SharedCalendar(
              id: calendar.id,
              title: calendar.title,
              isWritable: calendar.isWritable && isWritable,
            ),
      ],
      readableHealth: readableHealth.intersection(other.readableHealth),
      loggableHealth: loggableHealth.intersection(other.loggableHealth),
      contactFields: contactFields.intersection(other.contactFields),
    );
  }

  /// The server refuses an empty name and one of more than 128 characters.
  String get _nameOnWire {
    final name = deviceName.trim();
    return name.isEmpty ? 'Phone' : String.fromCharCodes(name.runes.take(128));
  }

  /// The body of the registration.
  JsonMap toWire(String token) => {
    'name': _nameOnWire,
    'grants': [for (final grant in effectiveGrants) grant.wireName],
    'token': token,
    'scope': {
      'calendar_ids': [for (final calendar in calendars) calendar.id],
      'calendars': [
        for (final calendar in calendars)
          {
            'id': calendar.id,
            'title': calendar.title,
            'writable': calendar.isWritable,
          },
      ],
      'health_metrics': [for (final m in readableHealth) m.wireName],
      'health_write_metrics': [
        for (final m in loggableHealth)
          if (m.canLog) m.wireName,
      ],
      'contact_fields': [for (final field in contactFields) field.name],
    },
    'features': const ['reminders.update', 'reminders.query'],
  };
}
