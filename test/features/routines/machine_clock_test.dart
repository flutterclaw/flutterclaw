import 'package:fc_client/fc_client.dart';
import 'package:fc_client/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/routines/schedule/machine_clock.dart';
import 'package:flutterclaw/features/routines/schedule/zones.dart';

void main() {
  final machine = FakeMachine();
  final at = DateTime.utc(2026, 3, 18, 10);
  final here = RoutineZone.phone.offsetAt(at);

  Routine due(String expression, DateTime next, {String? timeZone}) => Routine(
    machineId: machine.id,
    agentId: 'default',
    id: expression,
    name: expression,
    timing: RunByCron(expression, timeZone: timeZone),
    nextRunAt: next,
  );

  Duration? offsetFrom(List<Routine> routines) =>
      clockOf(machine, routines)?.offsetAt(at);

  test('when a routine is due tells the clock of its machine', () {
    // Seven in the morning in New York in summer.
    final next = DateTime.utc(2026, 7, 18, 11);
    expect(offsetFrom([due('0 7 * * *', next)]), const Duration(hours: -4));
  });

  test('a run that starts a little late does not confuse it', () {
    final next = DateTime.utc(2026, 7, 18, 1, 32);
    expect(
      offsetFrom([due('0 7 * * *', next)]),
      const Duration(hours: 5, minutes: 30),
    );
  });

  test('the weekday tells apart what the hour does not', () {
    // Monday, 7:00 in New Zealand, is Sunday, 18:00 in UTC.
    final next = DateTime.utc(2026, 1, 4, 18);
    expect(offsetFrom([due('0 7 * * 1', next)]), const Duration(hours: 13));
    // Sunday, 7:00 in Samoa.
    expect(offsetFrom([due('0 7 * * 0', next)]), const Duration(hours: -11));
  });

  test('a machine with the clock of this phone has that of this phone', () {
    final next = DateTime.utc(2026, 3, 19, 7).subtract(here);
    expect(clockOf(machine, [due('0 7 * * *', next)]), RoutineZone.phone);
  });

  test('nothing is guessed from what does not tell', () {
    expect(clockOf(machine, const []), isNull);
    expect(
      offsetFrom([
        due('0 * * * *', at),
        due('0 7 * * *', at, timeZone: 'Asia/Tokyo'),
        due('nonsense', at),
      ]),
      isNull,
    );
  });
}
