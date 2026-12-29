import 'dart:typed_data';

import 'field.dart';

/// A point of the curve of Ed25519, in extended coordinates (RFC 8032, 5.1.4).
///
/// It is another form of Curve25519, and signatures need it because it can add
/// points.
final class EdwardsPoint {
  EdwardsPoint._(this._x, this._y, this._z, this._t);

  static final EdwardsPoint identity = EdwardsPoint._(
    FieldElement.zero,
    FieldElement.one,
    FieldElement.one,
    FieldElement.zero,
  );

  static final EdwardsPoint base = () {
    final y = FieldElement.ofInt(4) * FieldElement.ofInt(5).inverted();
    return fromBytes(y.toBytes())!;
  }();

  static final FieldElement _d =
      FieldElement.ofInt(-121665) * FieldElement.ofInt(121666).inverted();
  static final FieldElement _twiceD = (_d + _d) * FieldElement.one;

  /// For each even place of a number in base 16: the point one to eight times.
  static final List<List<EdwardsPoint>> _baseTable = () {
    final table = <List<EdwardsPoint>>[];
    var point = base;
    for (var i = 0; i < 32; i++) {
      table.add(point._firstMultiples());
      point = point._doubled(8);
    }
    return table;
  }();

  final FieldElement _x;
  final FieldElement _y;
  final FieldElement _z;
  final FieldElement _t;

  /// Reads a point, or gives null when the bytes are none.
  static EdwardsPoint? fromBytes(List<int> bytes) {
    if (bytes.length != 32) return null;
    final sign = bytes[31] >> 7;
    final y = FieldElement.fromBytes(bytes);
    // A second way to write the same number is refused, as RFC 8032 asks.
    final canonical = y.toBytes()..[31] |= sign << 7;
    for (var i = 0; i < 32; i++) {
      if (canonical[i] != bytes[i]) return null;
    }
    // x² = (y² - 1) / (d·y² + 1)
    final ySquared = y.squared();
    final above = ySquared - FieldElement.one;
    final below = _d * ySquared + FieldElement.one;
    final belowCubed = below.squared() * below;
    var x =
        above *
        belowCubed *
        (above * belowCubed.squared() * below).powerForRoot();
    final check = below * x.squared();
    if (!(check - above).isZero) {
      if (!(check + above).isZero) return null;
      x = x * FieldElement.rootOfMinusOne;
    }
    if (x.isZero && sign == 1) return null;
    if (x.lowestBit != sign) x = -x;
    return EdwardsPoint._(x, y, FieldElement.one, x * y);
  }

  /// [scalar] times the base point. [scalar] has 32 bytes and is below 2^255.
  ///
  /// It takes the same steps for each number, because [scalar] is a secret.
  static EdwardsPoint multiplyBase(Uint8List scalar) {
    final digits = _digits(scalar);
    var sum = identity;
    for (var i = 1; i < 64; i += 2) {
      sum = sum + _select(_baseTable[i >> 1], digits[i]);
    }
    sum = sum._doubled(4);
    for (var i = 0; i < 64; i += 2) {
      sum = sum + _select(_baseTable[i >> 1], digits[i]);
    }
    return sum;
  }

  /// [scalar] times this point. The time depends on [scalar], so it is only for
  /// numbers that everybody may know.
  EdwardsPoint multiplyPublic(Uint8List scalar) {
    final digits = _digits(scalar);
    final table = _firstMultiples();
    var sum = identity;
    for (var i = 63; i >= 0; i--) {
      sum = sum._doubled(4);
      final digit = digits[i];
      if (digit > 0) sum = sum + table[digit - 1];
      if (digit < 0) sum = sum + -table[-digit - 1];
    }
    return sum;
  }

  EdwardsPoint operator +(EdwardsPoint other) {
    final a = (_y - _x) * (other._y - other._x);
    final b = (_y + _x) * (other._y + other._x);
    final c = _t * _twiceD * other._t;
    final z = _z * other._z;
    final d = z + z;
    return _join(b - a, d - c, d + c, b + a);
  }

  EdwardsPoint operator -() => EdwardsPoint._(-_x, _y, _z, -_t);

  /// The point with the sign of RFC 8032 in its highest bit.
  Uint8List toBytes() {
    final inverse = _z.inverted();
    return (_y * inverse).toBytes()..[31] |= (_x * inverse).lowestBit << 7;
  }

  /// The same point as X25519 writes it.
  Uint8List toMontgomery() => ((_z + _y) * (_z - _y).inverted()).toBytes();

  EdwardsPoint _doubled(int times) {
    var point = this;
    for (var i = 0; i < times; i++) {
      final a = point._x.squared();
      final b = point._y.squared();
      final c = point._z.squared();
      final h = a + b;
      final e = h - (point._x + point._y).squared();
      final g = a - b;
      point = _join(e, c + c + g, g, h);
    }
    return point;
  }

  List<EdwardsPoint> _firstMultiples() {
    final multiples = [this];
    for (var i = 1; i < 8; i++) {
      multiples.add(multiples.last + this);
    }
    return multiples;
  }

  static EdwardsPoint _join(
    FieldElement e,
    FieldElement f,
    FieldElement g,
    FieldElement h,
  ) => EdwardsPoint._(e * f, g * h, f * g, e * h);

  /// Writes a number in base 16 with digits from -8 to 8.
  static Int8List _digits(Uint8List scalar) {
    assert(scalar.length == 32 && scalar[31] < 128);
    final digits = Int8List(64);
    var carry = 0;
    for (var i = 0; i < 64; i++) {
      final digit = ((scalar[i >> 1] >> (4 * (i & 1))) & 15) + carry;
      carry = i == 63 ? 0 : (digit + 8) >> 4;
      digits[i] = digit - (carry << 4);
    }
    return digits;
  }

  /// [digit] times the point of which [table] holds the multiples. It reads all
  /// of them, so that nothing outside shows which one it took.
  static EdwardsPoint _select(List<EdwardsPoint> table, int digit) {
    final isNegative = (digit >> 63) & 1;
    final size = (digit ^ -isNegative) + isNegative;
    final x = identity._x.copy();
    final y = identity._y.copy();
    final z = identity._z.copy();
    final t = identity._t.copy();
    for (var i = 0; i < 8; i++) {
      // 1 when the difference is zero.
      final isIt = (((size ^ (i + 1)) - 1) >> 63) & 1;
      final candidate = table[i];
      x.replaceIf(isIt, candidate._x);
      y.replaceIf(isIt, candidate._y);
      z.replaceIf(isIt, candidate._z);
      t.replaceIf(isIt, candidate._t);
    }
    x.replaceIf(isNegative, -x);
    t.replaceIf(isNegative, -t);
    return EdwardsPoint._(x, y, z, t);
  }
}
