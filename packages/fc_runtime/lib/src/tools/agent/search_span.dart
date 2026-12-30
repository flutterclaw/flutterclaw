import 'package:fc_core/fc_core.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../kernel/zones.dart';
import '../../services/cron/schedule_text.dart' show parseDuration;
import '../tool_failure.dart';

/// The time that a call of `session_search` asks for, with `after` and `before`.
final class SearchSpan {
  const SearchSpan._(this.after, this.before, this._zone);

  /// Dates are days in [zone], where the user is.
  ///
  /// With an empty span nothing would be found, and the user be told that
  /// nothing was said. So the same day twice is meant as all of it, and any other
  /// one is a mistake.
  factory SearchSpan.of(
    JsonMap arguments, {
    required DateTime now,
    required tz.Location zone,
  }) {
    DateTime? timeOf(String key) {
      final text = arguments.text(key)?.trim();
      if (text == null) return null;
      final age = parseDuration(text);
      if (age != null) return now.subtract(age);
      final date = DateTime.tryParse(text);
      if (date == null) {
        throw ToolFailure(
          '"$text" is neither a date such as 2027-01-31 nor an age such as 7d.',
        );
      }
      return date.isUtc ? date : momentOf(date, zone);
    }

    final after = timeOf('after');
    final before = timeOf('before');
    if (after == null || before == null || before.isAfter(after)) {
      return SearchSpan._(after, before, zone);
    }
    final day = arguments.text('before')!.trim();
    if (day != arguments.text('after')!.trim() || !_day.hasMatch(day)) {
      throw const ToolFailure(
        'before has to be later than after. For a whole day give the next one '
        'as before.',
      );
    }
    final date = DateTime.parse(day);
    return SearchSpan._(
      after,
      momentOf(date.copyWith(day: date.day + 1), zone),
      zone,
    );
  }

  static final RegExp _day = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  /// Said at this time or later.
  final DateTime? after;

  /// Said before this time.
  final DateTime? before;
  final tz.Location _zone;

  bool get isEverything => after == null && before == null;

  /// The first day of notes that is meant, whose days are those of the calendar.
  DateTime? get firstDay => switch (after) {
    final moment? => wallClock(
      moment,
      _zone,
    ).copyWith(hour: 0, minute: 0, second: 0, millisecond: 0, microsecond: 0),
    null => null,
  };

  /// Before which notes have to be.
  DateTime? get end => switch (before) {
    final moment? => wallClock(moment, _zone),
    null => null,
  };
}
