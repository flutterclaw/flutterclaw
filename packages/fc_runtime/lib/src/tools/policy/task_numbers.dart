import 'dart:math';

import 'package:fc_core/fc_core.dart';

/// Whether [task] has the phone number [wanted] in it, with the code of its
/// country or as people write it at home.
///
/// Other numbers can stand next to it, as in "1. 612 345 678 (2 lines)". So every
/// row of groups of digits may be the one that is meant. The id of a group on
/// WhatsApp is longer than a number, and has no country.
bool hasNumber(String task, String wanted) {
  final full = wanted
      .replaceAll(RegExp(r'\D'), '')
      .replaceFirst(RegExp('^00'), '');
  if (full.length < _shortestNumber) return false;
  final forms = [full, ?otherFormOfNumber(full)];
  final text = task.replaceAll(_date, ',');
  return _run.allMatches(text).any((run) {
    final groups = _groupsOf(text, run);
    return forms.any((form) => _isAmong(groups, form));
  });
}

/// Shorter ones are times, prices and dates.
const int _shortestNumber = 7;
const int _shortestWithoutCode = 8;

/// No number is longer, with the code of its country.
const int _longestNumber = 15;

final RegExp _run = RegExp(r'\+?\d[\d ()./\u00a0\u2009\u202f\u2011-]{5,}\d');
final RegExp _digits = RegExp(r'\d+');

/// "2026-12-30" or "30.12.2026", unless it is a part of something longer.
final RegExp _date = RegExp(
  r'(?<!\d[./-]?|\+\d{1,3}[ (]{1,2})'
  r'(?:(?:19|20)\d\d([./-])(?:0?[1-9]|1[0-2])\1(?:0?[1-9]|[12]\d|3[01])'
  r'|(?:0?[1-9]|[12]\d|3[01])([./-])(?:0?[1-9]|[12]\d|3[01])\2(?:19|20)\d\d)'
  r'(?![./-]?\d)',
);

/// Digits without anything between them. With [hasCode] a number begins here that
/// names its country.
typedef _Group = ({String digits, bool hasCode});

List<_Group> _groupsOf(String text, RegExpMatch run) => [
  for (final match in _digits.allMatches(run[0]!))
    (
      digits: match[0]!,
      hasCode:
          run[0]!.startsWith('+') && match.start == 1 ||
          match[0]!.startsWith('00') &&
              !_isAfterHour.hasMatch(
                text.substring(
                  max(0, run.start + match.start - 2),
                  run.start + match.start,
                ),
              ),
    ),
];

/// Before the minutes of "8:00".
final RegExp _isAfterHour = RegExp(r'\d[:.,hH]$');

bool _isAmong(List<_Group> groups, String full) {
  // How many digits the last number with a code has so far.
  int? withCode;
  for (var first = 0; first < groups.length; first++) {
    final hasCode = groups[first].hasCode;
    if (hasCode) withCode = 0;
    var row = '';
    for (final group in groups.skip(first)) {
      row += group.digits;
      if (row.length > max(_longestNumber, full.length) + 2) break;
      if (hasCode) {
        if (row.replaceFirst(RegExp('^00'), '') == full) return true;
      } else if ((withCode == null || withCode + row.length > _longestNumber) &&
          (row == full || _isAtHome(row, full))) {
        return true;
      }
    }
    if (withCode != null) withCode += groups[first].digits.length;
  }
  return false;
}

/// Whether [local] is [full] without the code of its country. Many write a 0 or
/// something else in front instead of it; in Italy the 0 is a part of the number.
bool _isAtHome(String local, String full) {
  for (final MapEntry(key: opening, value: codes) in _insteadOfCode.entries) {
    if (!local.startsWith(opening)) continue;
    final number = local.substring(opening.length);
    if (number.length < _shortestWithoutCode || !full.endsWith(number)) {
      continue;
    }
    final code = full.substring(0, full.length - number.length);
    if ((codes ?? _countryCodes).contains(code)) return true;
  }
  return false;
}

/// What people dial in their own country before a number, with the codes of the
/// countries that do. Null stands for all.
const Map<String, Set<String>?> _insteadOfCode = {
  '': null,
  '0': null,
  '06': {'36'},
  '8': {'7', '370'},
  '80': {'375'},
};

/// All there are, and what messengers put before mobile numbers of Mexico and
/// Argentina. Any other digits belong to somebody else's number: 79 is Russia and
/// the 9 of a mobile phone there.
final Set<String> _countryCodes = {
  '1', '7', '521', '549', //
  for (final code in const [
    20, 27, 30, 31, 32, 33, 34, 36, 39, 40, 41, 43, 44, 45, 46, 47, 48, 49, //
    51, 52, 53, 54, 55, 56, 57, 58, 60, 61, 62, 63, 64, 65, 66, 81, 82, 84, //
    86, 90, 91, 92, 93, 94, 95, 98,
    211, 212, 213, 216, 218, 220, 221, 222, 223, 224, 225, 226, 227, 228, //
    229, 230, 231, 232, 233, 234, 235, 236, 237, 238, 239, 240, 241, 242, //
    243, 244, 245, 246, 247, 248, 249, 250, 251, 252, 253, 254, 255, 256, //
    257, 258, 260, 261, 262, 263, 264, 265, 266, 267, 268, 269, 290, 291, //
    297, 298, 299, 350, 351, 352, 353, 354, 355, 356, 357, 358, 359, 370, //
    371, 372, 373, 374, 375, 376, 377, 378, 380, 381, 382, 383, 385, 386, //
    387, 389, 420, 421, 423, 500, 501, 502, 503, 504, 505, 506, 507, 508, //
    509, 590, 591, 592, 593, 594, 595, 596, 597, 598, 599, 670, 672, 673, //
    674, 675, 676, 677, 678, 679, 680, 681, 682, 683, 685, 686, 687, 688, //
    689, 690, 691, 692, 850, 852, 853, 855, 856, 870, 880, 881, 882, 883, //
    886, 960, 961, 962, 963, 964, 965, 966, 967, 968, 970, 971, 972, 973, //
    974, 975, 976, 977, 979, 992, 993, 994, 995, 996, 998,
  ])
    '$code',
};
