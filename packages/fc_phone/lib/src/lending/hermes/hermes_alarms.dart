import 'package:fc_core/fc_core.dart' show Moments;
import 'package:fc_hermes/fc_hermes.dart';

import '../../consent/borrower.dart';
import '../../consent/lending_request.dart';
import '../../phone/clock_app.dart';
import '../../tools/support/alarm_words.dart';
import '../lending_failure.dart';
import 'hermes_capabilities.dart';

/// Alarms and timers. An agent sees and cancels only its own.
final class HermesAlarms {
  const HermesAlarms(this._desk);

  static const List<String> _days = [
    'monday',
    'tuesday',
    'wednesday',
    'thursday',
    'friday',
    'saturday',
    'sunday',
  ];
  static final RegExp _time = RegExp(r'^([01]\d|2[0-3]):([0-5]\d)$');

  final HermesDesk _desk;

  ClockApp get _clock => _desk.phone.clock;

  Future<DeviceData> list(HermesCall call) => _desk.gate.pass(
    LendingRequest(borrower: call.borrower, action: LentAction.readAlarms),
    (_, _) async => AlarmsData([
      for (final alarm in await _own(call.borrower))
        AlarmItem(
          id: alarm.id,
          isTimer: alarm.isTimer,
          label: alarm.label,
          state: 'scheduled',
          fireAt: switch (alarm.nextRing) {
            null => null,
            final at => _desk.zone.dateTime(at),
          },
          time: switch (alarm.time) {
            ClockTime(:final hour, :final minute) =>
              '${_two(hour)}:${_two(minute)}',
            null => null,
          },
          weekdays: [
            for (final day in alarm.weekdays.toList()..sort())
              if (day >= 1 && day <= 7) _days[day - 1],
          ],
        ),
    ]),
    cancel: call.cancel,
    begin: call.begin,
  );

  Future<DeviceData> create(CreateAlarm operation, HermesCall call) {
    final CreateAlarm(:at, :time, :weekdays) = operation;
    if ((at == null) == (time == null)) {
      throw const LendingFailure('Give either "at" or "time".');
    }
    if (at != null && weekdays.isNotEmpty) {
      throw const LendingFailure('"weekdays" belongs to "time", not to "at".');
    }
    _checkAhead(at);
    final clock = time == null ? null : _time.firstMatch(time);
    if (time != null && clock == null) {
      throw const LendingFailure('"time" is a time such as 07:30.');
    }
    final days = <int>{};
    for (final name in weekdays) {
      final day = _days.indexOf(name.toLowerCase()) + 1;
      if (day == 0) {
        throw const LendingFailure('"weekdays" has names such as "monday".');
      }
      days.add(day);
    }
    final label = _label(operation.label);
    return _desk.gate.pass(
      LendingRequest(
        borrower: call.borrower,
        action: LentAction.setAlarm,
        detail: cardLines([
          label,
          if (clock != null)
            alarmLine(
              _desk.say,
              ClockTime(int.parse(clock[1]!), int.parse(clock[2]!)),
              days,
            ),
        ]),
        from: at,
      ),
      (_, _) async {
        // The user may have taken their time.
        _checkAhead(at);
        final alarm = await _clock.set(
          at: at == null ? null : _desk.zone.dateTime(at),
          time: clock == null
              ? null
              : ClockTime(int.parse(clock[1]!), int.parse(clock[2]!)),
          weekdays: days,
          label: label,
        );
        return _created(alarm, call.borrower);
      },
      cancel: call.cancel,
      begin: call.begin,
    );
  }

  void _checkAhead(DateTime? at) {
    final now = _desk.clock.now();
    if (at == null || at.isAfter(now)) return;
    throw LendingFailure(
      'That moment has passed. Now it is ${_desk.zone.text(now)}.',
    );
  }

  Future<DeviceData> startTimer(StartTimer operation, HermesCall call) {
    final duration = operation.duration;
    if (duration < const Duration(seconds: 1) ||
        duration > const Duration(days: 1)) {
      throw const LendingFailure(
        'A timer runs between one second and 24 hours.',
      );
    }
    final label = _label(operation.label);
    return _desk.gate.pass(
      LendingRequest(
        borrower: call.borrower,
        action: LentAction.startTimer,
        detail: cardLines([label, _desk.say.length(duration)]),
      ),
      (_, _) async => _created(
        await _clock.startTimer(duration, label: label),
        call.borrower,
      ),
      cancel: call.cancel,
      begin: call.begin,
    );
  }

  Future<DeviceData> cancel(CancelAlarm operation, HermesCall call) =>
      _desk.gate.pass(
        LendingRequest(
          borrower: call.borrower,
          action: LentAction.cancelAlarm,
          detail: operation.id,
        ),
        describe: (_) async {
          final alarm = await _find(call.borrower, operation.id);
          final next = alarm.nextRing;
          return cardLines([
            alarm.label,
            if (next != null) _desk.say.moment(_desk.zone.wallAt(next)),
          ]);
        },
        (_, cancel) async {
          final alarm = await _find(call.borrower, operation.id);
          cancel.throwIfCancelled();
          await _clock.cancel(alarm.id);
          return const DoneData();
        },
        cancel: call.cancel,
        begin: call.begin,
      );

  DeviceData _created(PhoneAlarm? alarm, Borrower borrower) {
    // The clock app of Android does not say what it has made.
    if (alarm == null) return const DoneData();
    _desk.store.rememberAlarm(alarm.id, borrower);
    final next = alarm.nextRing;
    return CreatedData(
      alarm.id,
      fireAt: next == null ? null : _desk.zone.dateTime(next),
    );
  }

  Future<List<PhoneAlarm>> _own(Borrower borrower) async {
    final all = await _clock.alarms();
    _desk.store.keepAlarms(borrower, {for (final alarm in all) alarm.id});
    final own = _desk.store.alarmsOf(borrower);
    return [
      for (final alarm in all)
        if (own.contains(alarm.id)) alarm,
    ];
  }

  Future<PhoneAlarm> _find(Borrower borrower, String id) async =>
      (await _own(borrower)).where((alarm) => alarm.id == id).firstOrNull ??
      (throw const LendingFailure(
        'You have not set such an alarm, or it has rung already.',
      ));

  static String? _label(String? label) => label == null || label.trim().isEmpty
      ? null
      : limitedText(label.trim(), 'label', 100);

  static String _two(int number) => number.toString().padLeft(2, '0');
}
