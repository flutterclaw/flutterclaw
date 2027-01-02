import 'dart:typed_data';

import '../device.g.dart';
import 'native_exception.dart';

/// What agents can use on the phone. Everything that the platform lacks fails
/// with [NativeErrorCode.unsupported], and its permission says so before.
abstract interface class NativeDevice {
  Future<ClockSupport> clock();

  Future<DevicePermission> requestClock();

  /// The id of the alarm, or null where the clock app takes over.
  Future<String?> setAlarm(ClockAlarm alarm);

  Future<String?> startTimer(Duration duration, {String label = ''});

  Future<List<ClockAlarm>> alarms();

  Future<void> cancelAlarm(String id);

  Future<DevicePermission> remindersPermission();

  Future<DevicePermission> requestReminders();

  Future<List<ReminderList>> reminderLists();

  Future<List<Reminder>> reminders(ReminderQuery query);

  /// Null when it is gone.
  Future<Reminder?> reminder(String id);

  /// Creates a reminder, or changes the one with the same id, and returns how
  /// it was stored.
  Future<Reminder> saveReminder(Reminder reminder);

  Future<void> deleteReminder(String id);

  Future<DevicePermission> photosPermission();

  Future<DevicePermission> requestPhotos();

  /// The newest first. Their longer side has [maxSize] pixels at most.
  Future<List<PhotoData>> latestPhotos({
    int limit = 1,
    int maxSize = 1600,
    int quality = 85,
  });

  /// The picture in the file at [path] as a JPEG, upright and with [maxSize]
  /// pixels at most on its longer side. Null when the system cannot read it.
  Future<Uint8List?> copyPicture(
    String path, {
    required int maxSize,
    int quality = 85,
  });

  Future<DevicePermission> motionPermission();

  Future<DevicePermission> requestMotion();

  Future<List<MotionPeriod>> motionHistory({
    required DateTime from,
    required DateTime to,
    int limit = 100,
  });

  Future<StepCount> steps({required DateTime from, required DateTime to});

  Future<void> pressMediaKey(MediaKey key);

  /// The volume of music and videos between 0 and 1, after setting it to
  /// [level] unless that is null. Null on iOS, which keeps it to the user, and on
  /// phones with a fixed volume.
  Future<double?> volume([double? level]);

  /// Vibrates once, on Android also while the app is not on screen.
  Future<void> vibrate();

  Future<void> composeMessage(List<String> recipients, String text);

  Future<void> dial(String number);

  Future<void> setTorch(bool on);
}

final class PlatformDevice implements NativeDevice {
  PlatformDevice([DeviceHostApi? api]) : _api = api ?? DeviceHostApi();

  final DeviceHostApi _api;

  @override
  Future<ClockSupport> clock() => calling(
    _api.clock,
    absent: () => ClockSupport(
      alarms: false,
      timers: false,
      canList: false,
      canCancel: false,
      permission: DevicePermission.unsupported,
    ),
  );

  @override
  Future<DevicePermission> requestClock() =>
      calling(_api.requestClock, absent: () => DevicePermission.unsupported);

  @override
  Future<String?> setAlarm(ClockAlarm alarm) =>
      calling(() => _api.setAlarm(alarm));

  @override
  Future<String?> startTimer(Duration duration, {String label = ''}) =>
      calling(() => _api.startTimer(duration.inSeconds, label));

  @override
  Future<List<ClockAlarm>> alarms() => calling(_api.alarms);

  @override
  Future<void> cancelAlarm(String id) => calling(() => _api.cancelAlarm(id));

  @override
  Future<DevicePermission> remindersPermission() => calling(
    _api.remindersPermission,
    absent: () => DevicePermission.unsupported,
  );

  @override
  Future<DevicePermission> requestReminders() => calling(
    _api.requestReminders,
    absent: () => DevicePermission.unsupported,
  );

  @override
  Future<List<ReminderList>> reminderLists() => calling(_api.reminderLists);

  @override
  Future<List<Reminder>> reminders(ReminderQuery query) =>
      calling(() => _api.reminders(query));

  @override
  Future<Reminder?> reminder(String id) => calling(() => _api.reminder(id));

  @override
  Future<Reminder> saveReminder(Reminder reminder) =>
      calling(() => _api.saveReminder(reminder));

  @override
  Future<void> deleteReminder(String id) =>
      calling(() => _api.deleteReminder(id));

  @override
  Future<DevicePermission> photosPermission() => calling(
    _api.photosPermission,
    absent: () => DevicePermission.unsupported,
  );

  @override
  Future<DevicePermission> requestPhotos() =>
      calling(_api.requestPhotos, absent: () => DevicePermission.unsupported);

  @override
  Future<List<PhotoData>> latestPhotos({
    int limit = 1,
    int maxSize = 1600,
    int quality = 85,
  }) => calling(() => _api.latestPhotos(limit, maxSize, quality));

  @override
  Future<Uint8List?> copyPicture(
    String path, {
    required int maxSize,
    int quality = 85,
  }) => calling(
    () => _api.copyPicture(path, maxSize, quality),
    absent: () => null,
  );

  @override
  Future<DevicePermission> motionPermission() => calling(
    _api.motionPermission,
    absent: () => DevicePermission.unsupported,
  );

  @override
  Future<DevicePermission> requestMotion() =>
      calling(_api.requestMotion, absent: () => DevicePermission.unsupported);

  @override
  Future<List<MotionPeriod>> motionHistory({
    required DateTime from,
    required DateTime to,
    int limit = 100,
  }) => calling(
    () => _api.motionHistory(
      from.millisecondsSinceEpoch,
      to.millisecondsSinceEpoch,
      limit,
    ),
  );

  @override
  Future<StepCount> steps({required DateTime from, required DateTime to}) =>
      calling(
        () =>
            _api.steps(from.millisecondsSinceEpoch, to.millisecondsSinceEpoch),
      );

  @override
  Future<void> pressMediaKey(MediaKey key) =>
      calling(() => _api.pressMediaKey(key));

  @override
  Future<double?> volume([double? level]) => calling(() => _api.volume(level));

  @override
  Future<void> vibrate() => calling(_api.vibrate);

  @override
  Future<void> composeMessage(List<String> recipients, String text) =>
      calling(() => _api.composeMessage(recipients, text));

  @override
  Future<void> dial(String number) => calling(() => _api.dial(number));

  @override
  Future<void> setTorch(bool on) => calling(() => _api.setTorch(on));
}
