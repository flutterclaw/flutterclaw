import 'dart:typed_data';

import 'primitives.dart';

/// AES (FIPS 197) with a key that is prepared once.
///
/// The packages of this workspace offer CBC and CTR only as futures, and keys
/// of the ratchet must not wait between two steps.
final class Aes {
  Aes(List<int> key) : _encryptKeys = _expand(key) {
    _decryptKeys = _inverted(_encryptKeys);
  }

  static final Uint8List _box = Uint8List(256);
  static final Uint8List _inverseBox = Uint8List(256);

  /// One round for one byte, of the columns that it changes. The other three
  /// bytes of a word use the same table and turn the result.
  static final Uint32List _encryptTable = _tables();
  static final Uint32List _decryptTable = Uint32List(256);

  final Uint32List _encryptKeys;
  late final Uint32List _decryptKeys;

  static Uint32List _tables() {
    // Walks through the field by multiplying with 3 and dividing by 3, so that
    // `q` is always one divided by `p`.
    var p = 1;
    var q = 1;
    do {
      p ^= _double(p);
      q ^= q << 1;
      q ^= q << 2;
      q ^= q << 4;
      q &= 0xff;
      if (q & 0x80 != 0) q ^= 0x09;
      var spread = q;
      for (var i = 1; i < 5; i++) {
        spread ^= (q << i | q >> (8 - i)) & 0xff;
      }
      _box[p] = spread ^ 0x63;
    } while (p != 1);
    _box[0] = 0x63;

    final table = Uint32List(256);
    for (var i = 0; i < 256; i++) {
      final s = _box[i];
      _inverseBox[s] = i;
      final s2 = _double(s);
      table[i] = s2 << 24 | s << 16 | s << 8 | (s2 ^ s);
    }
    for (var i = 0; i < 256; i++) {
      _decryptTable[i] = _mixedBack(_inverseBox[i]);
    }
    return table;
  }

  static int _double(int value) =>
      ((value << 1) ^ (value & 0x80 == 0 ? 0 : 0x1b)) & 0xff;

  static int _mixedBack(int byte) {
    final x2 = _double(byte);
    final x4 = _double(x2);
    final x8 = _double(x4);
    return (x8 ^ x4 ^ x2) << 24 |
        (x8 ^ byte) << 16 |
        (x8 ^ x4 ^ byte) << 8 |
        (x8 ^ x2 ^ byte);
  }

  static int _substituted(int word) =>
      _box[word >> 24] << 24 |
      _box[(word >> 16) & 0xff] << 16 |
      _box[(word >> 8) & 0xff] << 8 |
      _box[word & 0xff];

  static int _turned(int word, int bits) =>
      (word >> bits | word << (32 - bits)) & 0xffffffff;

  static Uint32List _expand(List<int> key) {
    if (key.length != 16 && key.length != 32) {
      throw const CryptoFailure('key length');
    }
    // The tables come into being with the first use of this one.
    _encryptTable.length;
    final length = key.length ~/ 4;
    final words = Uint32List(4 * (length + 7));
    for (var i = 0; i < length; i++) {
      words[i] =
          key[4 * i] << 24 |
          key[4 * i + 1] << 16 |
          key[4 * i + 2] << 8 |
          key[4 * i + 3];
    }
    var constant = 1;
    for (var i = length; i < words.length; i++) {
      var word = words[i - 1];
      if (i % length == 0) {
        word = _substituted(_turned(word, 24)) ^ constant << 24;
        constant = _double(constant);
      } else if (length == 8 && i % length == 4) {
        word = _substituted(word);
      }
      words[i] = words[i - length] ^ word;
    }
    return words;
  }

  /// The keys of the rounds for the way back, in which the order of the steps is
  /// the same as for encrypting.
  static Uint32List _inverted(Uint32List keys) {
    final inverted = Uint32List(keys.length);
    for (var i = 0; i < keys.length; i += 4) {
      final from = keys.length - 4 - i;
      for (var j = 0; j < 4; j++) {
        final word = keys[from + j];
        inverted[i + j] = i == 0 || from == 0
            ? word
            : _mixedBack(word >> 24) ^
                  _turned(_mixedBack((word >> 16) & 0xff), 8) ^
                  _turned(_mixedBack((word >> 8) & 0xff), 16) ^
                  _turned(_mixedBack(word & 0xff), 24);
      }
    }
    return inverted;
  }

  /// Encrypts the four words of [block] in place.
  void encryptBlock(Uint32List block) =>
      _run(block, _encryptKeys, _encryptTable, _box, 1);

  /// Decrypts the four words of [block] in place.
  void decryptBlock(Uint32List block) =>
      _run(block, _decryptKeys, _decryptTable, _inverseBox, 3);

  /// Both ways are the same but for the tables and for the direction in which the
  /// rows move, which is [step].
  static void _run(
    Uint32List block,
    Uint32List keys,
    Uint32List table,
    Uint8List box,
    int step,
  ) {
    var a = block[0] ^ keys[0];
    var b = block[1] ^ keys[1];
    var c = block[2] ^ keys[2];
    var d = block[3] ^ keys[3];
    // What moves into the second row of the first column, and into its fourth.
    final isForward = step == 1;
    final last = keys.length - 4;
    int mixed(int w0, int w1, int w2, int w3, int key) {
      final t1 = table[(w1 >> 16) & 0xff];
      final t2 = table[(w2 >> 8) & 0xff];
      final t3 = table[w3 & 0xff];
      return table[w0 >> 24] ^
          (t1 >> 8 | (t1 & 0xff) << 24) ^
          (t2 >> 16 | (t2 & 0xffff) << 16) ^
          (t3 >> 24 | (t3 & 0xffffff) << 8) ^
          key;
    }

    int ended(int w0, int w1, int w2, int w3, int key) =>
        (box[w0 >> 24] << 24 |
            box[(w1 >> 16) & 0xff] << 16 |
            box[(w2 >> 8) & 0xff] << 8 |
            box[w3 & 0xff]) ^
        key;

    for (var i = 4; i < last; i += 4) {
      final b1 = isForward ? b : d;
      final d1 = isForward ? d : b;
      final a2 = mixed(a, b1, c, d1, keys[i]);
      final b2 = mixed(b, isForward ? c : a, d, isForward ? a : c, keys[i + 1]);
      final c2 = mixed(c, d1, a, b1, keys[i + 2]);
      final d2 = mixed(d, isForward ? a : c, b, isForward ? c : a, keys[i + 3]);
      a = a2;
      b = b2;
      c = c2;
      d = d2;
    }
    final b1 = isForward ? b : d;
    final d1 = isForward ? d : b;
    final a1 = isForward ? a : c;
    final c1 = isForward ? c : a;
    block[0] = ended(a, b1, c, d1, keys[last]);
    block[1] = ended(b, c1, d, a1, keys[last + 1]);
    block[2] = ended(c, d1, a, b1, keys[last + 2]);
    block[3] = ended(d, a1, b, c1, keys[last + 3]);
  }
}
