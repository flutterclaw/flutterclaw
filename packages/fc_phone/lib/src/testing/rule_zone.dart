import '../tools/support/local_zone.dart';

/// A zone whose changes are written down, so that tests of summer time behave
/// the same on every machine.
final class RuleZone extends LocalZone {
  RuleZone(this.standard, [this.changes = const []]);

  /// Central European time, as in Berlin, from 2026 to 2028.
  factory RuleZone.centralEurope() {
    const winter = Duration(hours: 1);
    const summer = Duration(hours: 2);
    DateTime at(int year, int month, int day) =>
        DateTime.utc(year, month, day, 1);
    return RuleZone(winter, [
      (at(2026, 3, 29), summer),
      (at(2026, 10, 25), winter),
      (at(2027, 3, 28), summer),
      (at(2027, 10, 31), winter),
      (at(2028, 3, 26), summer),
      (at(2028, 10, 29), winter),
    ]);
  }

  /// The offset before the first change.
  final Duration standard;

  /// From old to new: from which instant on which offset holds.
  final List<(DateTime, Duration)> changes;

  @override
  Duration offsetAt(DateTime instant) {
    var offset = standard;
    for (final (from, next) in changes) {
      if (instant.isBefore(from)) break;
      offset = next;
    }
    return offset;
  }
}
