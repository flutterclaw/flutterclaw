import 'package:intl/intl.dart' show DateFormat, toBeginningOfSentenceCase;

import 'generated/words.dart';

/// Several things in one text, and texts made of parts.
extension ListWords on Words {
  /// [text] with a capital letter, for the beginning of a line or a button. The
  /// days and months of many languages have none.
  String begin(String text) => toBeginningOfSentenceCase(text, localeName);

  /// "February", "February 2025", as the title above what happened in it.
  String monthOf(DateTime month, {required bool isThisYear}) => begin(
    (isThisYear ? DateFormat.LLLL(localeName) : DateFormat.yMMMM(localeName))
        .format(month),
  );

  /// "a, b and c", for the middle of a sentence.
  String list(List<String> items) {
    if (items.length < 2) return items.join();
    final last = _closeUp(appListLast(items[items.length - 2], items.last));
    return items.length == 2
        ? last
        : appListMore(row(items.sublist(0, items.length - 2)), last);
  }

  /// Thai has a space around a name in Latin letters, and none around "and" between
  /// two words of its own.
  String _closeUp(String two) =>
      localeName == 'th' ? two.replaceAll(_thaiGap, '') : two;

  /// "a, b, c", for facts that stand alone or after a colon.
  String row(List<String> items) =>
      items.isEmpty ? '' : items.reduce(appListMore);
}

final RegExp _thaiGap = RegExp(
  '(?<=[\u0E01-\u0E5B]) (?=และ )|(?<=และ) (?=[\u0E01-\u0E5B])',
);
