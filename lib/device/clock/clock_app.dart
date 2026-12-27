import 'package:fc_core/fc_core.dart';
import 'package:fc_native/fc_native.dart' as native;
import 'package:fc_phone/fc_phone.dart';

import '../permissions/guard.dart';

/// Alarms and timers, over fc_native: AlarmKit on iOS, which lists and cancels
/// them, and the clock app on Android, which only takes orders while the app is
/// on screen.
final class DeviceClockApp implements ClockApp {
  const DeviceClockApp({
    required this._device,
    required this._isAndroid,
    required this._abilities,
    this._clock = const SystemClock(),
  });

  final native.NativeDevice _device;
  final bool _isAndroid;
  final Set<PhoneAbility> _abilities;
  final Clock _clock;

  @override
  bool get canList => !_isAndroid && _abilities.contains(PhoneAbility.alarms);

  /// iOS lists alarms only, not the timers that are running.
  @override
  Future<List<PhoneAlarm>> alarms() => _run('read the alarms', () async {
    _checkCanList();
    final now = _now;
    return [for (final alarm in await _device.alarms()) _alarm(alarm, now)];
  });

  @override
  Future<PhoneAlarm?> set({
    DateTime? at,
    ClockTime? time,
    Set<int> weekdays = const {},
    String? label,
  }) => _run('set the alarm', () async {
    if ((at == null) == (time == null)) {
      throw const PhoneFailed('An alarm needs either a moment or a time.');
    }
    if (at != null && weekdays.isNotEmpty) {
      throw const PhoneFailed('A repeated alarm has a time, not a moment.');
    }
    if (weekdays.any((day) => day < 1 || day > 7)) {
      throw const PhoneFailed('Days of the week go from 1, Monday, to 7.');
    }
    if (time != null &&
        (time.hour < 0 ||
            time.hour > 23 ||
            time.minute < 0 ||
            time.minute > 59)) {
      throw const PhoneFailed('That is not a time of day.');
    }
    final now = _now;
    // Alarms ring on whole minutes, and never before what was asked.
    final moment = at == null ? null : _wholeMinute(at.toLocal());
    if (moment != null) {
      if (!moment.isAfter(now)) {
        throw const PhoneFailed('That time has passed.');
      }
      if (_isAndroid && moment.difference(now) > const Duration(hours: 24)) {
        throw const PhoneUnavailable(
          Obstacle.unsupported,
          'Android can only set an alarm for the next 24 hours. A calendar '
          'event with a reminder works for later days.',
        );
      }
    }
    final alarm = native.ClockAlarm(
      id: '',
      label: label?.trim() ?? '',
      hour: moment?.hour ?? time!.hour,
      minute: moment?.minute ?? time!.minute,
      weekdays: weekdays.toList()..sort(),
      dateMillis: moment?.millisecondsSinceEpoch,
      isOn: true,
    );
    final id = await _device.setAlarm(alarm);
    if (id == null) return null;
    alarm.id = id;
    return _alarm(alarm, now);
  });

  @override
  Future<PhoneAlarm?> startTimer(Duration duration, {String? label}) =>
      _run('start the timer', () async {
        if (duration < const Duration(seconds: 1) ||
            duration > const Duration(hours: 24)) {
          throw const PhoneFailed('A timer runs 1 second to 24 hours.');
        }
        final end = _now.add(duration);
        final name = label?.trim() ?? '';
        final id = await _device.startTimer(duration, label: name);
        if (id == null) return null;
        return PhoneAlarm(
          id: id,
          nextRing: end,
          label: name.isEmpty ? null : name,
          isTimer: true,
        );
      });

  @override
  Future<void> cancel(String id) => _run('cancel the alarm', () async {
    _checkCanList();
    try {
      await _device.cancelAlarm(id);
    } on native.NativeException catch (error) {
      if (error.code != native.NativeErrorCode.notFound) rethrow;
      throw const PhoneFailed('There is no such alarm.');
    }
  });

  DateTime get _now => _clock.now().toLocal();

  void _checkCanList() {
    if (canList) return;
    throw const PhoneUnavailable(
      Obstacle.unsupported,
      'Android does not let apps see or cancel alarms. The user can do that in '
      'the clock app.',
    );
  }

  Future<T> _run<T>(String what, Future<T> Function() call) => guard(what, () {
    requireAbility(_abilities, PhoneAbility.alarms);
    return call();
  });

  static DateTime _wholeMinute(DateTime time) {
    final start = DateTime(
      time.year,
      time.month,
      time.day,
      time.hour,
      time.minute,
    );
    return start == time ? start : start.add(const Duration(minutes: 1));
  }

  static PhoneAlarm _alarm(native.ClockAlarm alarm, DateTime now) {
    final once = alarm.dateMillis;
    final days = alarm.weekdays.toSet();
    return PhoneAlarm(
      id: alarm.id,
      nextRing: !alarm.isOn
          ? null
          : once != null && days.isEmpty
          ? DateTime.fromMillisecondsSinceEpoch(once)
          : _next(alarm.hour, alarm.minute, days, now),
      label: alarm.label.isEmpty ? null : alarm.label,
      time: once == null ? ClockTime(alarm.hour, alarm.minute) : null,
      weekdays: days,
    );
  }

  /// The next time the clock shows this on one of [days], or on any day.
  static DateTime _next(int hour, int minute, Set<int> days, DateTime now) {
    var day = 0;
    while (true) {
      final next = DateTime(now.year, now.month, now.day + day, hour, minute);
      if (next.isAfter(now) && (days.isEmpty || days.contains(next.weekday))) {
        return next;
      }
      day++;
    }
  }
}
