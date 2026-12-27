// Alarms, timers and reminders, which no plugin covers on both systems. Generate
// with tool/gen_pigeon.sh.
import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'fc_native',
    dartOut: 'lib/src/device.g.dart',
    kotlinOut: 'android/src/main/kotlin/ai/flutterclaw/fc_native/Device.g.kt',
    kotlinOptions: KotlinOptions(
      package: 'ai.flutterclaw.fc_native',
      errorClassName: 'DeviceError',
      includeErrorClass: false,
    ),
    swiftOut: 'ios/fc_native/Sources/fc_native/Device.g.swift',
    swiftOptions: SwiftOptions(
      errorClassName: 'DeviceError',
      includeErrorClass: false,
    ),
  ),
)
enum DevicePermission { granted, denied, notDetermined, unsupported }

/// What the clock of this phone lets an app do.
class ClockSupport {
  ClockSupport({
    required this.alarms,
    required this.timers,
    required this.canList,
    required this.canCancel,
    required this.permission,
  });

  bool alarms;
  bool timers;

  /// Android opens its clock app, which does not tell what became of the alarm.
  bool canList;
  bool canCancel;
  DevicePermission permission;
}

class ClockAlarm {
  ClockAlarm({
    required this.id,
    required this.label,
    required this.hour,
    required this.minute,
    required this.weekdays,
    required this.dateMillis,
    required this.isOn,
  });

  String id;
  String label;
  int hour;
  int minute;

  /// 1 is Monday. Empty for an alarm that rings once.
  List<int> weekdays;

  /// The day of an alarm that rings once, or null for the next time.
  int? dateMillis;
  bool isOn;
}

class ReminderList {
  ReminderList({
    required this.id,
    required this.name,
    required this.isDefault,
    required this.isWritable,
  });

  String id;
  String name;
  bool isDefault;
  bool isWritable;
}

class Reminder {
  Reminder({
    required this.id,
    required this.listId,
    required this.title,
    required this.notes,
    required this.dueMillis,
    required this.isAllDay,
    required this.isCompleted,
    required this.completedMillis,
    required this.priority,
    required this.url,
  });

  /// Empty for a new one.
  String id;

  /// Null for the default list.
  String? listId;
  String title;
  String? notes;
  int? dueMillis;
  bool isAllDay;
  bool isCompleted;
  int? completedMillis;

  /// 0 for none, 1 for the highest to 9 for the lowest, as in iCalendar.
  int priority;
  String? url;
}

class ReminderQuery {
  ReminderQuery({
    required this.listIds,
    required this.text,
    required this.dueFromMillis,
    required this.dueToMillis,
    required this.includeCompleted,
    required this.limit,
  });

  /// Empty for all lists.
  List<String> listIds;
  String? text;
  int? dueFromMillis;
  int? dueToMillis;
  bool includeCompleted;
  int limit;
}

/// Calls fail with `permission`, `unsupported`, `notFound` or `failed`.
@HostApi()
abstract class DeviceHostApi {
  @async
  ClockSupport clock();

  @async
  DevicePermission requestClock();

  /// Returns the id of the alarm, or null where the clock app takes over.
  @async
  String? setAlarm(ClockAlarm alarm);

  @async
  String? startTimer(int seconds, String label);

  @async
  List<ClockAlarm> alarms();

  @async
  void cancelAlarm(String id);

  @async
  DevicePermission remindersPermission();

  @async
  DevicePermission requestReminders();

  @async
  List<ReminderList> reminderLists();

  @async
  List<Reminder> reminders(ReminderQuery query);

  /// Creates or changes a reminder and returns how it was stored.
  @async
  Reminder saveReminder(Reminder reminder);

  @async
  void deleteReminder(String id);

  /// Opens the composer of the messages app. The user sends it.
  @async
  void composeMessage(List<String> recipients, String text);

  /// Opens the phone app with a number. The user calls.
  @async
  void dial(String number);

  @async
  void setTorch(bool on);
}
