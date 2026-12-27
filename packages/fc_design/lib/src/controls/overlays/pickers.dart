import 'package:flutter/widgets.dart';

import '../../foundation/theme.dart';
import 'pickers_apple.dart';
import 'pickers_material.dart';

/// A time of the day without a date or a zone.
@immutable
final class FcTime implements Comparable<FcTime> {
  const FcTime(this.hour, this.minute)
    : assert(hour >= 0 && hour < 24, '0 to 23'),
      assert(minute >= 0 && minute < 60, '0 to 59');

  /// The local time of [time].
  FcTime.of(DateTime time) : this(time.hour, time.minute);

  /// 0 to 23.
  final int hour;
  final int minute;

  int get inMinutes => hour * 60 + minute;

  @override
  int compareTo(FcTime other) => inMinutes - other.inMinutes;

  @override
  bool operator ==(Object other) =>
      other is FcTime && other.hour == hour && other.minute == minute;

  @override
  int get hashCode => inMinutes;

  /// `07:05`, for logs and storage. Not for people.
  @override
  String toString() =>
      '${'$hour'.padLeft(2, '0')}:${'$minute'.padLeft(2, '0')}';
}

/// Asks for a day. Null if the user cancelled. The result is at midnight, local
/// time.
Future<DateTime?> showFcDatePicker(
  BuildContext context, {
  required DateTime initial,
  required DateTime first,
  required DateTime last,
  String? title,
}) async {
  assert(!last.isBefore(first), 'The last day is before the first one');
  final from = _day(first);
  final to = _day(last);
  var day = _day(initial);
  if (day.isBefore(from)) day = from;
  if (day.isAfter(to)) day = to;
  final chosen = await (context.fc.isApple
      ? pickAppleDate(context, day, first: from, last: to, title: title)
      : pickMaterialDate(context, day, first: from, last: to, title: title));
  return chosen == null ? null : _day(chosen);
}

DateTime _day(DateTime time) => DateTime(time.year, time.month, time.day);

/// Asks for a time of the day, with 12 or 24 hours as the phone is set. Null if
/// the user cancelled.
Future<FcTime?> showFcTimePicker(
  BuildContext context, {
  required FcTime initial,
  String? title,
}) => context.fc.isApple
    ? pickAppleTime(context, initial, title: title)
    : pickMaterialTime(context, initial, title: title);
