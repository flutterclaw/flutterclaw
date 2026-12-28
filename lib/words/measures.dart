import 'package:intl/intl.dart';

import 'generated/words.dart';

/// Sizes and amounts in the language of the user.
extension MeasureWords on Words {
  /// "812 B", "1.4 MB". In steps of 1000, as the system shows them.
  String bytes(int count) {
    var value = count.toDouble();
    var step = 0;
    while (value >= 999.5 && step < 3) {
      value /= 1000;
      step++;
    }
    final text = NumberFormat(
      step == 0 || value >= 100 ? '#,##0' : '#,##0.#',
      localeName,
    ).format(value);
    return switch (step) {
      0 => measureBytes(text),
      1 => measureKilobytes(text),
      2 => measureMegabytes(text),
      _ => measureGigabytes(text),
    };
  }

  /// "331 MB" for a little more than 330: less would not be enough.
  String bytesToFree(int count) {
    final step = count < 1000000000 ? 1000000 : 100000000;
    return bytes((count / step).ceil() * step);
  }

  /// "1,284".
  String number(num count) =>
      NumberFormat.decimalPattern(localeName).format(count);

  /// "1.3M", "200K".
  String shortNumber(num count) =>
      NumberFormat.compact(locale: localeName).format(count);

  /// "850 tokens", "1.3M tokens".
  String tokens(int count) =>
      measureTokens(count, count < 10000 ? number(count) : shortNumber(count));

  /// "$1.20". Companies charge for their models in dollars. Small amounts are not
  /// shown as nothing.
  String dollars(double amount) {
    final money = NumberFormat.simpleCurrency(locale: localeName, name: 'USD');
    if (amount > 0 && amount < 0.01) return measureLessThan(money.format(0.01));
    return money.format(amount);
  }

  /// "42 %".
  String percent(double share) =>
      NumberFormat.percentPattern(localeName).format(share);
}
