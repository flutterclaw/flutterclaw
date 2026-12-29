import 'dart:typed_data';

/// A number modulo 2^255 - 19, the field of Curve25519 and Ed25519.
///
/// It is held in ten limbs of 26 and 25 bits in turn, so that products and
/// their sums fit into the integers of the machine. Nothing here branches on
/// the value or uses it as an index, because the numbers may be secret.
///
/// A sum or a difference is not carried. Up to four of them may be added before
/// the result is multiplied, which leaves ample room in 64 bits.
final class FieldElement {
  FieldElement._(this._limbs);

  /// Reads 32 bytes, the lowest first. The highest bit is ignored.
  factory FieldElement.fromBytes(List<int> bytes) {
    final limbs = Int64List(10);
    for (var i = 0; i < 10; i++) {
      final start = _offsets[i];
      final first = start >> 3;
      var word = 0;
      for (var j = 0; j < 5 && first + j < 32; j++) {
        word |= (bytes[first + j] & 0xff) << (8 * j);
      }
      limbs[i] = (word >> (start & 7)) & _mask(i);
    }
    return FieldElement._(limbs).._carry();
  }

  factory FieldElement.ofInt(int value) =>
      FieldElement._(Int64List(10)..[0] = value).._carry();

  static final FieldElement zero = FieldElement.ofInt(0);
  static final FieldElement one = FieldElement.ofInt(1);

  /// The square root of -1.
  static final FieldElement rootOfMinusOne = () {
    final two = FieldElement.ofInt(2);
    final power = two.powerForRoot();
    return power * power * two;
  }();

  static const List<int> _offsets = [
    0, 26, 51, 77, 102, 128, 153, 179, 204, 230, //
  ];

  final Int64List _limbs;

  static int _bits(int limb) => limb.isEven ? 26 : 25;

  static int _mask(int limb) => (1 << _bits(limb)) - 1;

  FieldElement copy() => FieldElement._(Int64List.fromList(_limbs));

  FieldElement operator +(FieldElement other) {
    final sum = Int64List(10);
    for (var i = 0; i < 10; i++) {
      sum[i] = _limbs[i] + other._limbs[i];
    }
    return FieldElement._(sum);
  }

  FieldElement operator -(FieldElement other) {
    final difference = Int64List(10);
    for (var i = 0; i < 10; i++) {
      difference[i] = _limbs[i] - other._limbs[i];
    }
    return FieldElement._(difference);
  }

  FieldElement operator -() => zero - this;

  FieldElement scaled(int factor) {
    final product = Int64List(10);
    for (var i = 0; i < 10; i++) {
      product[i] = _limbs[i] * factor;
    }
    return FieldElement._(product).._carry();
  }

  /// The factor 19 is 2^255 modulo the prime, and two limbs of 25 bits are half
  /// a bit short each, which gives the factor 2.
  FieldElement operator *(FieldElement other) {
    final f0 = _limbs[0], g0 = other._limbs[0];
    final f1 = _limbs[1], g1 = other._limbs[1];
    final f2 = _limbs[2], g2 = other._limbs[2];
    final f3 = _limbs[3], g3 = other._limbs[3];
    final f4 = _limbs[4], g4 = other._limbs[4];
    final f5 = _limbs[5], g5 = other._limbs[5];
    final f6 = _limbs[6], g6 = other._limbs[6];
    final f7 = _limbs[7], g7 = other._limbs[7];
    final f8 = _limbs[8], g8 = other._limbs[8];
    final f9 = _limbs[9], g9 = other._limbs[9];

    final h0 =
        f0 * g0 +
        38 * f1 * g9 +
        19 * f2 * g8 +
        38 * f3 * g7 +
        19 * f4 * g6 +
        38 * f5 * g5 +
        19 * f6 * g4 +
        38 * f7 * g3 +
        19 * f8 * g2 +
        38 * f9 * g1;
    final h1 =
        f0 * g1 +
        f1 * g0 +
        19 * f2 * g9 +
        19 * f3 * g8 +
        19 * f4 * g7 +
        19 * f5 * g6 +
        19 * f6 * g5 +
        19 * f7 * g4 +
        19 * f8 * g3 +
        19 * f9 * g2;
    final h2 =
        f0 * g2 +
        2 * f1 * g1 +
        f2 * g0 +
        38 * f3 * g9 +
        19 * f4 * g8 +
        38 * f5 * g7 +
        19 * f6 * g6 +
        38 * f7 * g5 +
        19 * f8 * g4 +
        38 * f9 * g3;
    final h3 =
        f0 * g3 +
        f1 * g2 +
        f2 * g1 +
        f3 * g0 +
        19 * f4 * g9 +
        19 * f5 * g8 +
        19 * f6 * g7 +
        19 * f7 * g6 +
        19 * f8 * g5 +
        19 * f9 * g4;
    final h4 =
        f0 * g4 +
        2 * f1 * g3 +
        f2 * g2 +
        2 * f3 * g1 +
        f4 * g0 +
        38 * f5 * g9 +
        19 * f6 * g8 +
        38 * f7 * g7 +
        19 * f8 * g6 +
        38 * f9 * g5;
    final h5 =
        f0 * g5 +
        f1 * g4 +
        f2 * g3 +
        f3 * g2 +
        f4 * g1 +
        f5 * g0 +
        19 * f6 * g9 +
        19 * f7 * g8 +
        19 * f8 * g7 +
        19 * f9 * g6;
    final h6 =
        f0 * g6 +
        2 * f1 * g5 +
        f2 * g4 +
        2 * f3 * g3 +
        f4 * g2 +
        2 * f5 * g1 +
        f6 * g0 +
        38 * f7 * g9 +
        19 * f8 * g8 +
        38 * f9 * g7;
    final h7 =
        f0 * g7 +
        f1 * g6 +
        f2 * g5 +
        f3 * g4 +
        f4 * g3 +
        f5 * g2 +
        f6 * g1 +
        f7 * g0 +
        19 * f8 * g9 +
        19 * f9 * g8;
    final h8 =
        f0 * g8 +
        2 * f1 * g7 +
        f2 * g6 +
        2 * f3 * g5 +
        f4 * g4 +
        2 * f5 * g3 +
        f6 * g2 +
        2 * f7 * g1 +
        f8 * g0 +
        38 * f9 * g9;
    final h9 =
        f0 * g9 +
        f1 * g8 +
        f2 * g7 +
        f3 * g6 +
        f4 * g5 +
        f5 * g4 +
        f6 * g3 +
        f7 * g2 +
        f8 * g1 +
        f9 * g0;
    return FieldElement._(
      Int64List(10)
        ..[0] = h0
        ..[1] = h1
        ..[2] = h2
        ..[3] = h3
        ..[4] = h4
        ..[5] = h5
        ..[6] = h6
        ..[7] = h7
        ..[8] = h8
        ..[9] = h9,
    ).._carry();
  }

  /// This number squared [times] times.
  FieldElement squared([int times = 1]) {
    var result = this;
    for (var i = 0; i < times; i++) {
      result = result * result;
    }
    return result;
  }

  /// One divided by this number, and zero for zero.
  FieldElement inverted() {
    final (power, eleven) = _longPower();
    return power.squared(5) * eleven;
  }

  /// This number to the power of (p - 5) / 8, from which a square root is made.
  FieldElement powerForRoot() {
    final (power, _) = _longPower();
    return power.squared(2) * this;
  }

  /// This number to the powers of 2^250 - 1 and of 11.
  (FieldElement, FieldElement) _longPower() {
    final two = squared();
    final nine = two.squared(2) * this;
    final eleven = nine * two;
    final ones5 = eleven.squared() * nine;
    final ones10 = ones5.squared(5) * ones5;
    final ones20 = ones10.squared(10) * ones10;
    final ones40 = ones20.squared(20) * ones20;
    final ones50 = ones40.squared(10) * ones10;
    final ones100 = ones50.squared(50) * ones50;
    final ones200 = ones100.squared(100) * ones100;
    return (ones200.squared(50) * ones50, eleven);
  }

  /// Brings each limb back to its size. Two rounds are needed after a product.
  void _carry() {
    for (var round = 0; round < 2; round++) {
      for (var i = 0; i < 10; i++) {
        final bits = _bits(i);
        final carry = (_limbs[i] + (1 << (bits - 1))) >> bits;
        _limbs[i] -= carry << bits;
        if (i == 9) {
          _limbs[0] += 19 * carry;
        } else {
          _limbs[i + 1] += carry;
        }
      }
    }
  }

  /// Exchanges the values of two numbers when [bit] is 1.
  static void swapIf(int bit, FieldElement a, FieldElement b) {
    final mask = -bit;
    for (var i = 0; i < 10; i++) {
      final difference = mask & (a._limbs[i] ^ b._limbs[i]);
      a._limbs[i] ^= difference;
      b._limbs[i] ^= difference;
    }
  }

  /// Takes over the value of [other] when [bit] is 1.
  void replaceIf(int bit, FieldElement other) {
    final mask = -bit;
    for (var i = 0; i < 10; i++) {
      _limbs[i] ^= mask & (_limbs[i] ^ other._limbs[i]);
    }
  }

  /// The smallest form in 32 bytes, the lowest first.
  Uint8List toBytes() {
    final limbs = copy()
      .._carry()
      .._carry();
    final h = limbs._limbs;
    // How often the prime fits, which is -1, 0 or 1 here.
    var fits = (19 * h[9] + (1 << 24)) >> 25;
    for (var i = 0; i < 10; i++) {
      fits = (h[i] + fits) >> _bits(i);
    }
    h[0] += 19 * fits;
    for (var i = 0; i < 10; i++) {
      final carry = h[i] >> _bits(i);
      h[i] &= _mask(i);
      if (i < 9) h[i + 1] += carry;
    }
    final bytes = Uint8List(32);
    var held = 0;
    var heldBits = 0;
    var at = 0;
    for (var i = 0; i < 10; i++) {
      held |= h[i] << heldBits;
      heldBits += _bits(i);
      while (heldBits >= 8) {
        bytes[at++] = held & 0xff;
        held >>= 8;
        heldBits -= 8;
      }
    }
    bytes[31] = held;
    return bytes;
  }

  /// 1 or 0. The lowest bit tells a number from its negative.
  int get lowestBit => toBytes()[0] & 1;

  bool get isZero {
    var bits = 0;
    for (final byte in toBytes()) {
      bits |= byte;
    }
    return bits == 0;
  }
}
