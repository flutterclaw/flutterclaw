import 'dart:math';

import '../../phone/body.dart';
import '../support/local_zone.dart';
import 'health_metrics.dart';

/// Sleep that is closer together than this is one night.
const Duration _pause = Duration(hours: 3);

/// What was measured of one day's sleep. Hours; null where nothing was.
final class Night {
  Night(this.date, this.from, this.to, this.hours);

  /// The day it ends on, as `YYYY-MM-DD`.
  final String date;
  DateTime from;
  DateTime to;
  final Map<SleepKind, double?> hours;

  static const Map<SleepKind, String> _names = {
    SleepKind.asleep: 'asleep',
    SleepKind.inBed: 'in_bed',
    SleepKind.awake: 'awake',
    SleepKind.core: 'core',
    SleepKind.deep: 'deep',
    SleepKind.rem: 'rem',
  };

  static Map<String, Object?> named(Map<SleepKind, double?> hours) => {
    for (final MapEntry(:key, :value) in _names.entries)
      value: rounded(hours[key]),
  };

  Map<String, Object?> toJson(LocalZone zone) => {
    'date': date,
    'from': zone.text(from),
    'to': zone.text(to),
    ...named(hours),
  };
}

/// The nights in [spans] that end after [after] and not after [until].
///
/// Several apps and watches can report the same night. Their hours are not
/// added: of each night the one that tells the stages of sleep, or else the
/// most sleep, is believed.
List<Night> nightsOf(
  List<SleepSpan> spans, {
  required DateTime after,
  required DateTime until,
  required LocalZone zone,
}) {
  final sorted = [
    for (final span in spans)
      if (span.period.end.isAfter(span.period.start)) span,
  ]..sort((a, b) => a.period.start.compareTo(b.period.start));
  final nights = <String, Night>{};
  var session = <SleepSpan>[];
  var end = DateTime.utc(0);
  void close() {
    if (session.isEmpty || !end.isAfter(after) || end.isAfter(until)) return;
    final date = zone.day(end);
    final night = _night(date, session, end);
    final earlier = nights[date];
    if (earlier == null) {
      nights[date] = night;
      return;
    }
    // A nap on the same day.
    earlier.to = night.to;
    for (final MapEntry(:key, :value) in night.hours.entries) {
      if (value != null) earlier.hours[key] = (earlier.hours[key] ?? 0) + value;
    }
  }

  for (final span in sorted) {
    if (session.isNotEmpty && span.period.start.difference(end) > _pause) {
      close();
      session = [];
    }
    if (session.isEmpty || span.period.end.isAfter(end)) {
      end = span.period.end;
    }
    session.add(span);
  }
  close();
  return nights.values.toList();
}

Night _night(String date, List<SleepSpan> session, DateTime end) {
  final sources = <String?, List<SleepSpan>>{};
  for (final span in session) {
    (sources[span.source] ??= []).add(span);
  }
  const sleeping = {
    SleepKind.asleep,
    SleepKind.core,
    SleepKind.deep,
    SleepKind.rem,
  };
  const stages = {SleepKind.core, SleepKind.deep, SleepKind.rem};
  int rank(List<SleepSpan> spans) =>
      spans.any((span) => stages.contains(span.kind)) ? 1 : 0;
  final best = sources.values.reduce((a, b) {
    final byStages = rank(a) - rank(b);
    if (byStages != 0) return byStages > 0 ? a : b;
    return (_hours(a, sleeping) ?? 0) >= (_hours(b, sleeping) ?? 0) ? a : b;
  });
  // Time in bed is often noticed by the phone while a watch tells the stages.
  var inBed = _hours(best, const {SleepKind.inBed});
  if (inBed == null) {
    for (final spans in sources.values) {
      final other = _hours(spans, const {SleepKind.inBed});
      if (other != null) inBed = max(other, inBed ?? 0);
    }
  }
  return Night(date, session.first.period.start, end, {
    SleepKind.asleep: _hours(best, sleeping),
    SleepKind.inBed: inBed,
    for (final kind in const [
      SleepKind.awake,
      SleepKind.core,
      SleepKind.deep,
      SleepKind.rem,
    ])
      kind: _hours(best, {kind}),
  });
}

/// The time covered by spans of [kinds], counting overlaps once. [spans] are
/// sorted by their start.
double? _hours(List<SleepSpan> spans, Set<SleepKind> kinds) {
  var covered = Duration.zero;
  DateTime? reached;
  for (final span in spans) {
    if (!kinds.contains(span.kind)) continue;
    final Period(:start, :end) = span.period;
    final from = reached != null && reached.isAfter(start) ? reached : start;
    if (end.isAfter(from)) covered += end.difference(from);
    if (reached == null || end.isAfter(reached)) reached = end;
  }
  return reached == null ? null : covered.inSeconds / 3600;
}
