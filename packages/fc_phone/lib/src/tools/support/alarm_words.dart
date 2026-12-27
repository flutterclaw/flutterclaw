import 'package:fc_core/fc_core.dart' show Phrases;

import '../../phone/clock_app.dart' show ClockTime;

/// `07:00 on Mon, Tue`, or `07:00, once` without [weekdays], where Monday is 1.
String alarmLine(Phrases say, ClockTime time, Set<int> weekdays) {
  final clock = say.formats.time(
    DateTime.utc(2000, 1, 1, time.hour, time.minute),
  );
  return weekdays.isEmpty
      ? say('{time}, once', {'time': clock})
      : say('{time} on {days}', {
          'time': clock,
          'days': say.list(
            (weekdays.toList()..sort()).map(say.formats.weekday),
          ),
        });
}
