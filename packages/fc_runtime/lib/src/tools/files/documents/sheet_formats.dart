import 'xml_reader.dart';

/// What the numbers of a sheet stand for. A date is stored as a count of days,
/// which nobody would recognize.
final class SheetFormats {
  /// [ids] are the number formats of the styles of cells, in their order, and
  /// [custom] the patterns of those that the file describes itself.
  SheetFormats(
    List<int> ids,
    Map<int, String> custom, {
    required bool startsIn1904,
  }) : _kinds = [for (final id in ids) _kindOf(id, custom[id])],
       // Excel believes that 1900 was a leap year, so that days from March 1900
       // on count from here.
       _epoch = startsIn1904 ? DateTime.utc(1904) : DateTime.utc(1899, 12, 30);

  factory SheetFormats.read(String? styles, {required bool startsIn1904}) {
    final custom = <int, String>{};
    final ids = <int>[];
    var isCellFormat = false;
    for (final event in readXml(styles ?? '')) {
      switch (event) {
        case XmlOpen(name: 'numFmt'):
          if (int.tryParse(event['numFmtId'] ?? '') case final id?) {
            custom[id] = event['formatCode'] ?? '';
          }
        case XmlOpen(name: 'cellXfs', isEmpty: false):
          isCellFormat = true;
        case XmlClose(name: 'cellXfs'):
          isCellFormat = false;
        case XmlOpen(name: 'xf') when isCellFormat:
          ids.add(int.tryParse(event['numFmtId'] ?? '') ?? 0);
        default:
      }
    }
    return SheetFormats(ids, custom, startsIn1904: startsIn1904);
  }

  final List<_Kind> _kinds;
  final DateTime _epoch;

  String write(String raw, int style) {
    final number = double.tryParse(raw);
    return number == null ? raw : writeNumber(number, style);
  }

  String writeNumber(double number, int style) {
    if (!number.isFinite) return '$number';
    final kind = style >= 0 && style < _kinds.length
        ? _kinds[style]
        : _Kind.number;
    switch (kind) {
      case _Kind.percent:
        return '${_plain(number * 100)}%';
      case _Kind.date || _Kind.time || _Kind.dateTime
          when number >= 0 && number < 2958466:
        final at = _epoch.add(
          Duration(seconds: (number * Duration.secondsPerDay).round()),
        );
        final text = at.toIso8601String();
        final day = text.substring(0, 10);
        final time = text.substring(11, 19);
        return kind == _Kind.date
            ? day
            : kind == _Kind.time && number < 1
            ? time
            : '$day $time';
      default:
        return _plain(number);
    }
  }

  /// Without the last digits, which are only noise: 0.1 + 0.2.
  static String _plain(double number) {
    if (number == number.roundToDouble() && number.abs() < 1e15) {
      return number.toStringAsFixed(0);
    }
    return '${double.parse(number.toStringAsPrecision(15))}';
  }

  static _Kind _kindOf(int id, String? code) {
    if (code == null) {
      return switch (id) {
        9 || 10 => _Kind.percent,
        14 || 15 || 16 || 17 => _Kind.date,
        18 || 19 || 20 || 21 || 45 || 46 || 47 => _Kind.time,
        22 => _Kind.dateTime,
        >= 27 && <= 36 || >= 50 && <= 58 => _Kind.date,
        _ => _Kind.number,
      };
    }
    // Colors, languages and quoted words are not part of the pattern.
    final pattern = code
        .split(';')
        .first
        .replaceAll(RegExp(r'"[^"]*"|\\.|\[(?![hms]+\])[^\]]*\]|_.|\*.'), '')
        .toLowerCase();
    if (pattern.contains('general')) return _Kind.number;
    final hasDay = pattern.contains(RegExp('[yd]')) || pattern == 'mmm';
    final hasTime = pattern.contains(RegExp('[hs]'));
    return hasDay
        ? (hasTime ? _Kind.dateTime : _Kind.date)
        : hasTime
        ? _Kind.time
        : pattern.contains('%')
        ? _Kind.percent
        : _Kind.number;
  }
}

enum _Kind { number, percent, date, time, dateTime }
