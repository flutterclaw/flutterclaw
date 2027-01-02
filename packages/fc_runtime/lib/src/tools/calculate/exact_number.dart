/// A fraction. Money does not survive binary floating point: there 0.1 + 0.2 is
/// not 0.3, and a sum over a year is off by a cent.
final class ExactNumber implements Comparable<ExactNumber> {
  const ExactNumber._(this._above, this._below);

  factory ExactNumber.whole(int value) =>
      ExactNumber._(BigInt.from(value), BigInt.one);

  /// [digits] with the last [places] of them behind the decimal mark.
  factory ExactNumber.decimal(String digits, {int places = 0}) =>
      ExactNumber._(BigInt.parse(digits), BigInt.from(10).pow(places));

  static final ExactNumber zero = ExactNumber.whole(0);

  /// Places behind the decimal mark of a number that would have more.
  static const int roundedPlaces = 10;
  static const int _maxExactPlaces = 30;

  final BigInt _above;

  /// Always positive.
  final BigInt _below;

  bool get isZero => _above == BigInt.zero;
  bool get isNegative => _above.isNegative;
  ExactNumber get size => ExactNumber._(_above.abs(), _below);

  ExactNumber operator -() => ExactNumber._(-_above, _below);

  ExactNumber operator +(ExactNumber other) {
    // The usual cases in a column, without looking for common factors.
    if (_below == other._below) {
      return ExactNumber._(_above + other._above, _below);
    }
    if (_below % other._below == BigInt.zero) {
      final times = _below ~/ other._below;
      return ExactNumber._(_above + other._above * times, _below);
    }
    if (other._below % _below == BigInt.zero) return other + this;
    return ExactNumber._(
      _above * other._below + other._above * _below,
      _below * other._below,
    )._reduced;
  }

  ExactNumber operator -(ExactNumber other) => this + -other;

  ExactNumber operator *(ExactNumber other) =>
      ExactNumber._(_above * other._above, _below * other._below)._reduced;

  /// [other] is not zero.
  ExactNumber operator /(ExactNumber other) => ExactNumber._(
    other.isNegative ? -_above * other._below : _above * other._below,
    _below * other._above.abs(),
  )._reduced;

  /// Halves are rounded away from zero, as with money.
  ExactNumber rounded(int places) {
    final scale = BigInt.from(10).pow(places);
    final two = BigInt.two;
    final size = (_above.abs() * scale * two + _below) ~/ (_below * two);
    return ExactNumber._(isNegative ? -size : size, scale);
  }

  /// The value when it is a whole number that is not large.
  int? get asSmallInt {
    final whole = _reduced;
    return whole._below == BigInt.one && whole._above.isValidInt
        ? whole._above.toInt()
        : null;
  }

  /// With a dot as decimal mark and at least [places] behind it. What does not
  /// end is rounded.
  ({String text, bool isRounded}) written({int places = 0}) {
    final needed = _places;
    final isRounded = needed == null;
    final exact = isRounded ? rounded(roundedPlaces)._reduced : this;
    final shown = [places, needed ?? exact._places ?? 0].reduce(_larger);
    final digits =
        exact._above.abs() * BigInt.from(10).pow(shown) ~/ exact._below;
    final padded = digits.toString().padLeft(shown + 1, '0');
    final end = padded.length - shown;
    final sign = exact.isNegative ? '-' : '';
    final behind = shown == 0 ? '' : '.${padded.substring(end)}';
    return (
      text: '$sign${padded.substring(0, end)}$behind',
      isRounded: isRounded,
    );
  }

  /// Places that show the whole value, or null when it goes on for too long.
  int? get _places {
    var rest = _reduced._below;
    int countOf(int factor) {
      final by = BigInt.from(factor);
      var count = 0;
      while (rest % by == BigInt.zero) {
        rest ~/= by;
        count++;
      }
      return count;
    }

    final places = _larger(countOf(2), countOf(5));
    return rest == BigInt.one && places <= _maxExactPlaces ? places : null;
  }

  ExactNumber get _reduced {
    final common = _above.gcd(_below);
    return common == BigInt.one
        ? this
        : ExactNumber._(_above ~/ common, _below ~/ common);
  }

  static int _larger(int a, int b) => a > b ? a : b;

  @override
  int compareTo(ExactNumber other) =>
      (_above * other._below).compareTo(other._above * _below);
}
