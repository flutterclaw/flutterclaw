import 'package:intl/intl.dart' show toBeginningOfSentenceCase;

import 'generated/words.dart';

/// Several things in one text, and texts made of parts.
extension ListWords on Words {
  /// [text] with a capital letter, for the beginning of a line or a button. The
  /// days and months of many languages have none.
  String begin(String text) => toBeginningOfSentenceCase(text, localeName);

  /// "a, b and c", for the middle of a sentence.
  String list(List<String> items) {
    if (items.length < 2) return items.join();
    final last = appListLast(items[items.length - 2], items.last);
    return items.length == 2
        ? last
        : appListMore(row(items.sublist(0, items.length - 2)), last);
  }

  /// "a, b, c", for facts that stand alone or after a colon.
  String row(List<String> items) =>
      items.isEmpty ? '' : items.reduce(appListMore);
}

extension CommandWords on String {
  /// The same, with commands such as `/newbot` in one piece: a line can end after
  /// a slash.
  String get withWholeCommands =>
      replaceAll(RegExp('(?<![A-Za-z0-9/:.])/(?=[a-z])'), '/\u2060');
}
