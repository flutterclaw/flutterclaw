import 'package:fc_client/fc_client.dart';
import 'package:fc_runtime/fc_runtime.dart' show CronExpression;

import 'zones.dart';

/// The clock [machine] reads its schedules with, as far as [routines] of it
/// tell. Machines do not say it themselves, but when they run something that is
/// due at 7:00.
///
/// Null when nothing gives it away.
RoutineZone? clockOf(Machine machine, Iterable<Routine> routines) {
  if (machine.kind == MachineKind.phone) return RoutineZone.phone;
  for (final routine in routines) {
    final next = routine.nextRunAt?.toUtc();
    if (next == null) continue;
    if (routine.timing case RunByCron(:final expression, timeZone: null)) {
      final cron = CronExpression.tryParse(expression);
      if (cron == null) continue;
      if (_clockBehind(cron, next) case final clock?) return clock;
    }
  }
  return null;
}

RoutineZone? _clockBehind(CronExpression cron, DateTime next) {
  if (cron.hours.length > 1 || cron.minutes.length > 1) return null;
  final behind =
      cron.hours.single * 60 +
      cron.minutes.single -
      next.hour * 60 -
      next.minute;
  // Clocks differ by quarters of an hour. A machine may start a little late.
  final quarters = (behind / 15).round();
  if ((behind - quarters * 15).abs() > 5) return null;
  const day = 24 * 4;
  final candidates = [
    // The usual ones first: from Hawaii to New Zealand in its summer.
    for (final sure in [true, false])
      for (var each = quarters - day; each <= quarters + day; each += day)
        if (each >= -12 * 4 &&
            each <= 14 * 4 &&
            sure == (each >= -10 * 4 && each <= 13 * 4))
          Duration(minutes: each * 15),
  ].where((offset) => cron.runsOn(next.add(offset)));
  final own = RoutineZone.phone.offsetAt(next);
  if (candidates.contains(own)) return RoutineZone.phone;
  final found = candidates.firstOrNull;
  return found == null ? null : RoutineZone.fixed(found);
}
