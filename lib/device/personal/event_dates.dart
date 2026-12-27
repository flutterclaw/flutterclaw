/// Days of the calendar in local time. The constructor of [DateTime] is used
/// instead of adding 24 hours, which is wrong on the two days that the clocks
/// change.
library;

DateTime dayOf(DateTime moment) {
  final local = moment.toLocal();
  return DateTime(local.year, local.month, local.day);
}

DateTime dayAfter(DateTime day) => DateTime(day.year, day.month, day.day + 1);

DateTime dayBefore(DateTime day) => DateTime(day.year, day.month, day.day - 1);

/// The end of an all-day event in the contract: the midnight after its last
/// day. A time of day on [end] counts as the rest of that day.
DateTime allDayEnd(DateTime start, DateTime end) {
  final local = end.toLocal();
  final midnight = dayOf(local);
  final rounded = local.isAfter(midnight) ? dayAfter(midnight) : midnight;
  final first = dayOf(start);
  return rounded.isAfter(first) ? rounded : dayAfter(first);
}

/// How many days of the calendar lie between two midnights.
int daysBetween(DateTime from, DateTime to) => DateTime.utc(
  to.year,
  to.month,
  to.day,
).difference(DateTime.utc(from.year, from.month, from.day)).inDays;
