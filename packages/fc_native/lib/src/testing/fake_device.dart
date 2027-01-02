import 'dart:typed_data';

import '../api/native_device.dart';
import '../api/native_exception.dart';
import '../device.g.dart';

final class FakeDevice implements NativeDevice {
  /// Of the clock, reminders, photos and motion alike.
  DevicePermission allowed = DevicePermission.granted;

  /// What the user says when asked.
  DevicePermission answer = DevicePermission.granted;

  final Map<String, ClockAlarm> setAlarms = {};
  final Map<String, Duration> timers = {};
  final Map<String, Reminder> stored = {};
  List<ReminderList> lists = [
    ReminderList(
      id: 'inbox',
      name: 'Reminders',
      isDefault: true,
      isWritable: true,
    ),
  ];
  List<PhotoData> photos = const [];

  /// What the system makes of the picture at a path. It reads none by itself.
  Uint8List? Function(String path, int maxSize)? copiesPicture;
  List<MotionPeriod> motions = const [];
  StepCount counted = StepCount();

  final List<MediaKey> pressedKeys = [];
  final List<String> dialed = [];
  final List<({List<String> recipients, String text})> messages = [];
  bool isTorchOn = false;
  int vibrations = 0;

  /// Null for a phone that keeps it to the user.
  double? level = 0.5;
  int _nextId = 1;

  String _newId() => '${_nextId++}';

  void _check() {
    if (allowed != DevicePermission.granted &&
        allowed != DevicePermission.limited) {
      throw const NativeException(NativeErrorCode.permission, 'Not allowed');
    }
  }

  Future<DevicePermission> _request() async {
    if (allowed == DevicePermission.notDetermined) allowed = answer;
    return allowed;
  }

  @override
  Future<ClockSupport> clock() async => ClockSupport(
    alarms: true,
    timers: true,
    canList: true,
    canCancel: true,
    permission: allowed,
  );

  @override
  Future<DevicePermission> requestClock() => _request();

  @override
  Future<String?> setAlarm(ClockAlarm alarm) async {
    _check();
    final id = _newId();
    setAlarms[id] = ClockAlarm(
      id: id,
      label: alarm.label,
      hour: alarm.hour,
      minute: alarm.minute,
      weekdays: alarm.weekdays,
      dateMillis: alarm.dateMillis,
      isOn: alarm.isOn,
    );
    return id;
  }

  @override
  Future<String?> startTimer(Duration duration, {String label = ''}) async {
    _check();
    final id = _newId();
    timers[id] = duration;
    return id;
  }

  @override
  Future<List<ClockAlarm>> alarms() async {
    _check();
    return List.of(setAlarms.values);
  }

  @override
  Future<void> cancelAlarm(String id) async {
    _check();
    if (setAlarms.remove(id) == null && timers.remove(id) == null) {
      throw const NativeException(NativeErrorCode.notFound, 'No such alarm');
    }
  }

  @override
  Future<DevicePermission> remindersPermission() async => allowed;

  @override
  Future<DevicePermission> requestReminders() => _request();

  @override
  Future<List<ReminderList>> reminderLists() async {
    _check();
    return lists;
  }

  @override
  Future<List<Reminder>> reminders(ReminderQuery query) async {
    _check();
    final text = query.text?.toLowerCase();
    bool matches(Reminder reminder) {
      final due = reminder.dueMillis;
      final from = query.dueFromMillis;
      final to = query.dueToMillis;
      return (query.listIds.isEmpty ||
              query.listIds.contains(reminder.listId)) &&
          (text == null || reminder.title.toLowerCase().contains(text)) &&
          (from == null || (due != null && due >= from)) &&
          (to == null || (due != null && due < to)) &&
          (query.includeCompleted || !reminder.isCompleted);
    }

    return stored.values.where(matches).take(query.limit).toList();
  }

  @override
  Future<Reminder?> reminder(String id) async {
    _check();
    return stored[id];
  }

  @override
  Future<Reminder> saveReminder(Reminder reminder) async {
    _check();
    if (reminder.id.isNotEmpty && !stored.containsKey(reminder.id)) {
      throw const NativeException(NativeErrorCode.notFound, 'No such reminder');
    }
    final id = reminder.id.isEmpty ? _newId() : reminder.id;
    return stored[id] = Reminder(
      id: id,
      listId: reminder.listId ?? lists.firstWhere((list) => list.isDefault).id,
      title: reminder.title,
      notes: reminder.notes,
      dueMillis: reminder.dueMillis,
      isAllDay: reminder.isAllDay,
      isCompleted: reminder.isCompleted,
      completedMillis: reminder.completedMillis,
      priority: reminder.priority,
      url: reminder.url,
    );
  }

  @override
  Future<void> deleteReminder(String id) async {
    _check();
    if (stored.remove(id) == null) {
      throw const NativeException(NativeErrorCode.notFound, 'No such reminder');
    }
  }

  @override
  Future<DevicePermission> photosPermission() async => allowed;

  @override
  Future<DevicePermission> requestPhotos() => _request();

  @override
  Future<List<PhotoData>> latestPhotos({
    int limit = 1,
    int maxSize = 1600,
    int quality = 85,
  }) async {
    _check();
    return photos.take(limit).toList();
  }

  @override
  Future<Uint8List?> copyPicture(
    String path, {
    required int maxSize,
    int quality = 85,
  }) async => copiesPicture?.call(path, maxSize);

  @override
  Future<DevicePermission> motionPermission() async => allowed;

  @override
  Future<DevicePermission> requestMotion() => _request();

  @override
  Future<List<MotionPeriod>> motionHistory({
    required DateTime from,
    required DateTime to,
    int limit = 100,
  }) async {
    _check();
    return motions.take(limit).toList();
  }

  @override
  Future<StepCount> steps({
    required DateTime from,
    required DateTime to,
  }) async {
    _check();
    return counted;
  }

  @override
  Future<void> pressMediaKey(MediaKey key) async {
    if (!hasMediaKeys) {
      throw const NativeException(NativeErrorCode.unsupported, 'No keys');
    }
    pressedKeys.add(key);
  }

  /// False as on iOS.
  bool hasMediaKeys = true;

  @override
  Future<double?> volume([double? level]) async {
    if (this.level == null || level == null) return this.level;
    return this.level = level;
  }

  @override
  Future<void> vibrate() async => vibrations++;

  @override
  Future<void> composeMessage(List<String> recipients, String text) async =>
      messages.add((recipients: recipients, text: text));

  @override
  Future<void> dial(String number) async => dialed.add(number);

  @override
  Future<void> setTorch(bool on) async => isTorchOn = on;
}
