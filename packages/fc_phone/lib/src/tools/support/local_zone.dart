/// The local time of the phone: what a clock on the wall shows.
///
/// Models read and write wall times; instants are what they are compared and
/// stored as. Tests give a zone of their own, so that summer time changes can
/// be tried on any machine.
abstract base class LocalZone {
  const LocalZone();

  /// The zone of the process.
  static const LocalZone system = _SystemZone();

  /// How far local time is ahead of UTC at [instant].
  Duration offsetAt(DateTime instant);

  /// [instant] as the value to hand to the phone.
  DateTime dateTime(DateTime instant) => instant.toUtc();

  /// The wall time at [instant], as a UTC value whose fields are what the
  /// clock shows.
  DateTime wallAt(DateTime instant) => instant.toUtc().add(offsetAt(instant));

  /// The moment the clock shows these values. A time that is skipped in spring
  /// stands for the moment an hour later, and of a time that happens twice in
  /// autumn the first is meant. Fields may overflow, as in [DateTime].
  DateTime instant(
    int year,
    int month,
    int day, [
    int hour = 0,
    int minute = 0,
    int second = 0,
  ]) {
    final wall = DateTime.utc(year, month, day, hour, minute, second);
    final before = offsetAt(wall.subtract(const Duration(days: 1)));
    final after = offsetAt(wall.add(const Duration(days: 1)));
    DateTime? found;
    for (final offset in {before, after}) {
      final guess = wall.subtract(offset);
      if (offsetAt(guess) == offset &&
          (found == null || guess.isBefore(found))) {
        found = guess;
      }
    }
    return dateTime(found ?? wall.subtract(before));
  }

  /// The first moment of the day [days] after the day of [instant].
  DateTime startOfDay(DateTime instant, [int days = 0]) {
    final wall = wallAt(instant);
    return this.instant(wall.year, wall.month, wall.day + days);
  }

  /// ISO 8601 with the offset, to the second: `2027-03-28T03:30:00+02:00`.
  String text(DateTime instant) {
    final offset = offsetAt(instant);
    final minutes = offset.inMinutes.abs();
    final sign = offset.isNegative ? '-' : '+';
    final wall = wallAt(instant).toIso8601String().substring(0, 19);
    return '$wall$sign${_two(minutes ~/ 60)}:${_two(minutes % 60)}';
  }

  /// The date on the wall at [instant]: `2027-03-28`.
  String day(DateTime instant) =>
      wallAt(instant).toIso8601String().substring(0, 10);

  static String _two(int number) => number.toString().padLeft(2, '0');
}

final class _SystemZone extends LocalZone {
  const _SystemZone();

  @override
  Duration offsetAt(DateTime instant) => instant.toLocal().timeZoneOffset;

  @override
  DateTime dateTime(DateTime instant) => instant.toLocal();
}
