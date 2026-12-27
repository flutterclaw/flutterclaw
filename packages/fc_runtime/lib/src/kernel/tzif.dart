import 'dart:convert';
import 'dart:typed_data';

import 'package:timezone/timezone.dart' as tz;

/// Last year for which the yearly rule of a zone is written out.
const int _lastYear = 2100;

/// Reads a compiled time zone as systems store it (RFC 9636).
///
/// Throws a [FormatException] for anything else, also for files of the first
/// version, which end in 2037 without a rule for the years after.
tz.Location readTzif(String name, Uint8List bytes) {
  try {
    return _read(name, bytes);
  } on RangeError {
    throw FormatException('The time zone $name ends too early.');
  }
}

tz.Location _read(String name, Uint8List bytes) {
  final first = _Header.at(bytes, 0);
  if (first.version < 2) {
    throw FormatException('The time zone $name has an old format.');
  }
  // The first block has 32-bit times and is repeated with 64 bits.
  final header = _Header.at(bytes, first.end(timeSize: 4));
  final data = ByteData.sublistView(bytes);
  final times = header.start;
  final types = times + header.timeCount * 8;
  final zones = types + header.timeCount;
  final names = zones + header.typeCount * 6;

  final transitionAt = [
    for (var i = 0; i < header.timeCount; i++) data.getInt64(times + i * 8),
  ];
  final transitionZone = [
    for (var i = 0; i < header.timeCount; i++) bytes[types + i],
  ];
  final read = [
    for (var i = 0; i < header.typeCount; i++)
      tz.TimeZone(
        Duration(seconds: data.getInt32(zones + i * 6)),
        isDst: bytes[zones + i * 6 + 4] == 1,
        abbreviation: _textAt(bytes, names + bytes[zones + i * 6 + 5]),
      ),
  ];
  if (transitionZone.any((index) => index >= read.length)) {
    throw FormatException('The time zone $name is damaged.');
  }

  final footer = header.end(timeSize: 8) + 1;
  final rule = latin1.decode(
    Uint8List.sublistView(bytes, footer, bytes.indexOf(10, footer)),
  );
  if (_YearlyRule.tryParse(rule) case final yearly?) {
    final standard = read.length;
    read.addAll([yearly.standard, yearly.summer]);
    final last = transitionAt.lastOrNull;
    final from = last == null
        ? 1970
        : DateTime.fromMillisecondsSinceEpoch(last * 1000, isUtc: true).year;
    for (var year = from; year <= _lastYear; year++) {
      final changes = [
        (yearly.start.secondsIn(year, yearly.standard), standard + 1),
        (yearly.end.secondsIn(year, yearly.summer), standard),
      ]..sort((a, b) => a.$1.compareTo(b.$1));
      for (final (at, zone) in changes) {
        if (last != null && at <= last) continue;
        transitionAt.add(at);
        transitionZone.add(zone);
      }
    }
  }
  return tz.Location(
    name,
    // The first change of many zones is written as the beginning of time, which
    // is before the first DateTime.
    [
      for (final seconds in transitionAt)
        seconds < tz.minTime ~/ 1000 ? tz.minTime : seconds * 1000,
    ],
    transitionZone,
    read,
  );
}

String _textAt(Uint8List bytes, int start) =>
    latin1.decode(Uint8List.sublistView(bytes, start, bytes.indexOf(0, start)));

final class _Header {
  _Header.at(Uint8List bytes, int offset)
    : version = bytes[offset + 4] - 0x30,
      start = offset + 44,
      _counts = [
        for (var i = 0; i < 6; i++)
          ByteData.sublistView(bytes).getUint32(offset + 20 + i * 4),
      ] {
    if (latin1.decode(Uint8List.sublistView(bytes, offset, offset + 4)) !=
        'TZif') {
      throw const FormatException('This is not a time zone.');
    }
  }

  final int version;

  /// Where the data begins.
  final int start;

  final List<int> _counts;

  int get timeCount => _counts[3];
  int get typeCount => _counts[4];

  /// Where the data ends, with times of [timeSize] bytes.
  int end({required int timeSize}) {
    final [utc, standard, leaps, times, types, characters] = _counts;
    return start +
        times * (timeSize + 1) +
        types * 6 +
        characters +
        leaps * (timeSize + 4) +
        standard +
        utc;
  }
}

/// The two changes of every year, such as `CET-1CEST,M3.5.0,M10.5.0/3`.
final class _YearlyRule {
  _YearlyRule(this.standard, this.summer, this.start, this.end);

  static final RegExp _shape = RegExp(
    r'^(<[^>]+>|[A-Za-z]+)([-+\d:]+)'
    r'(<[^>]+>|[A-Za-z]+)([-+\d:]+)?,'
    r'((?:M\d+\.\d\.\d|J?\d+)(?:/[-+\d:]+)?),'
    r'((?:M\d+\.\d\.\d|J?\d+)(?:/[-+\d:]+)?)$',
  );

  /// Null when the clocks no longer change.
  static _YearlyRule? tryParse(String text) {
    final match = _shape.firstMatch(text);
    if (match == null) return null;
    // Counted to the west, unlike everything else.
    final standard = -_seconds(match[2]!);
    final summer = switch (match[4]) {
      final offset? => -_seconds(offset),
      null => standard + 3600,
    };
    tz.TimeZone zone(int offset, String name, {required bool isDst}) =>
        tz.TimeZone(
          Duration(seconds: offset),
          isDst: isDst,
          abbreviation: name.replaceAll(RegExp('[<>]'), ''),
        );
    return _YearlyRule(
      zone(standard, match[1]!, isDst: false),
      zone(summer, match[3]!, isDst: true),
      _Change.parse(match[5]!),
      _Change.parse(match[6]!),
    );
  }

  final tz.TimeZone standard;
  final tz.TimeZone summer;

  /// The change to summer time. In the south it is the later one of a year.
  final _Change start;
  final _Change end;
}

final class _Change {
  const _Change(this._dayIn, this._time);

  factory _Change.parse(String text) {
    final [day, ...time] = text.split('/');
    return _Change(
      _dayRule(day),
      time.isEmpty ? 2 * 3600 : _seconds(time.single),
    );
  }

  final DateTime Function(int year) _dayIn;

  /// Seconds after midnight; may be negative or more than a day.
  final int _time;

  /// The instant of the change in [year], while [before] still applies.
  int secondsIn(int year, tz.TimeZone before) =>
      _dayIn(year).millisecondsSinceEpoch ~/ 1000 +
      _time -
      before.offset.inSeconds;

  static DateTime Function(int year) _dayRule(String text) {
    final numbers = [
      for (final part in text.replaceAll(RegExp('[MJ]'), '').split('.'))
        int.parse(part),
    ];
    if (text.startsWith('M')) {
      final [month, week, weekday] = numbers;
      return (year) {
        final first = DateTime.utc(year, month);
        final day = 1 + (weekday - first.weekday) % 7 + (week - 1) * 7;
        final last = DateTime.utc(year, month + 1, 0).day;
        return DateTime.utc(year, month, day > last ? day - 7 : day);
      };
    }
    final [day] = numbers;
    if (!text.startsWith('J')) return (year) => DateTime.utc(year, 1, 1 + day);
    // Counts as if there were no leap day.
    return (year) {
      final date = DateTime.utc(2001, 1, day);
      return DateTime.utc(year, date.month, date.day);
    };
  }
}

/// Reads `-3`, `+5:30` or `1:00:00`.
int _seconds(String text) {
  final parts = text.replaceFirst(RegExp('^[-+]'), '').split(':');
  var seconds = 0;
  for (var i = 0; i < 3; i++) {
    seconds = seconds * 60 + (i < parts.length ? int.parse(parts[i]) : 0);
  }
  return text.startsWith('-') ? -seconds : seconds;
}
