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

  /// "1.3M", "200K". German has nothing shorter for thousands: "48.200".
  String shortNumber(num count) {
    // Turkish and Vietnamese shorten a thousand to one letter. "4 B" reads as four
    // bytes there, and "4 N" as nothing.
    final short = switch (localeName) {
      'tr' || 'vi' => NumberFormat.compactLong(locale: localeName),
      _ => NumberFormat.compact(locale: localeName),
    }.format(count);
    // What has no short form comes without separators.
    return RegExp(r'^\d{4,}$').hasMatch(short) ? number(count) : short;
  }

  /// "850 tokens", "1.3M tokens".
  String tokens(int count) =>
      count < 10000 ? measureTokens(count, number(count)) : shortTokens(count);

  /// "8K tokens". The word goes with the thousand or the million that is read
  /// before it, and not with the last digit of [count], which nobody sees.
  String shortTokens(int count) =>
      measureTokens(count < 1000000 ? 1000 : 1000000, shortNumber(count));

  /// "$1.20". Companies charge for their models in dollars. Small amounts are not
  /// shown as nothing.
  String dollars(double amount) {
    final money = NumberFormat.simpleCurrency(locale: localeName, name: 'USD');
    if (amount > 0 && amount < 0.01) return measureLessThan(money.format(0.01));
    return money.format(amount);
  }

  /// "42 %".
  /// "0.4", for a wait that is felt.
  String seconds(Duration time) => NumberFormat.decimalPatternDigits(
    locale: localeName,
    decimalDigits: 1,
  ).format(time.inMilliseconds / 1000);

  String percent(double share) =>
      NumberFormat.percentPattern(localeName).format(share);
}
