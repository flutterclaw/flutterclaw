import 'package:meta/meta.dart';

/// Alarms that ring even when the phone is silent.
abstract interface class ClockApp {
  /// Whether [alarms] and [cancel] work. Android hands an alarm over to its
  /// clock app and never hears of it again.
  bool get canList;

  /// Alarms and timers this app has set.
  Future<List<PhoneAlarm>> alarms();

  /// Exactly one of [at], for one that rings once, and [time] is set. Returns
  /// null when the phone does not tell what became of it.
  Future<PhoneAlarm?> set({
    DateTime? at,
    ClockTime? time,
    Set<int> weekdays = const {},
    String? label,
  });

  Future<PhoneAlarm?> startTimer(Duration duration, {String? label});

  Future<void> cancel(String id);
}

@immutable
final class PhoneAlarm {
  const PhoneAlarm({
    required this.id,
    required this.nextRing,
    this.label,
    this.time,
    this.weekdays = const {},
    this.isTimer = false,
  });

  final String id;
  final DateTime? nextRing;
  final String? label;

  /// Of an alarm that rings again.
  final ClockTime? time;

  /// 1 is Monday. Empty for one that rings once.
  final Set<int> weekdays;
  final bool isTimer;
}

@immutable
final class ClockTime {
  const ClockTime(this.hour, this.minute);

  final int hour;
  final int minute;
}
