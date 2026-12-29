import 'dart:typed_data';

import 'aes.dart';
import 'primitives.dart';

/// AES in CTR mode, which is the same in both directions. All 16 bytes of [iv]
/// count up.
Uint8List aesCtr(List<int> bytes, List<int> key, List<int> iv) {
  final aes = Aes(key);
  final counter = _block(iv);
  final stream = Uint32List(4);
  final output = Uint8List.fromList(bytes);
  for (var at = 0; at < output.length; at += 16) {
    stream.setAll(0, counter);
    aes.encryptBlock(stream);
    for (var i = 0; i < 16 && at + i < output.length; i++) {
      output[at + i] ^= stream[i >> 2] >> (24 - 8 * (i & 3));
    }
    for (var i = 3; i >= 0; i--) {
      counter[i]++;
      if (counter[i] != 0) break;
    }
  }
  return output;
}

/// Encrypts with AES-CBC and the padding of PKCS #7, piece by piece.
final class AesCbcEncrypter extends _Cbc {
  AesCbcEncrypter(super.key, super.iv);

  @override
  int _ready(int length) => length - length % 16;

  @override
  void _run(Uint32List block) {
    for (var i = 0; i < 4; i++) {
      block[i] ^= _previous[i];
    }
    _aes.encryptBlock(block);
    _previous.setAll(0, block);
  }

  /// The last block, which exists in any case.
  Uint8List finish() {
    final missing = 16 - _rest.length;
    return add(Uint8List(missing)..fillRange(0, missing, missing));
  }
}

/// Decrypts what [AesCbcEncrypter] made. Nothing here proves who wrote it.
final class AesCbcDecrypter extends _Cbc {
  AesCbcDecrypter(super.key, super.iv);

  final Uint32List _kept = Uint32List(4);

  /// One block stays back, because the last one carries the padding.
  @override
  int _ready(int length) => length == 0 ? 0 : (length - 1) & ~15;

  @override
  void _run(Uint32List block) {
    _kept.setAll(0, block);
    _aes.decryptBlock(block);
    for (var i = 0; i < 4; i++) {
      block[i] ^= _previous[i];
    }
    _previous.setAll(0, _kept);
  }

  /// The last bytes. Throws a [CryptoFailure] when the length or the padding is
  /// wrong.
  Uint8List finish() {
    if (_rest.length != 16) throw const CryptoFailure('length');
    final last = _through(_rest, 16);
    final padding = last[15];
    var isWrong = padding == 0 || padding > 16;
    for (var i = 1; i <= 16; i++) {
      isWrong |= i <= padding && last[16 - i] != padding;
    }
    if (isWrong) throw const CryptoFailure('padding');
    return last.sublist(0, 16 - padding);
  }
}

abstract base class _Cbc {
  _Cbc(List<int> key, List<int> iv) : _aes = Aes(key), _previous = _block(iv);

  final Aes _aes;
  final Uint32List _previous;
  Uint8List _rest = Uint8List(0);

  /// How many of [length] bytes can go through now.
  int _ready(int length);

  void _run(Uint32List block);

  /// Takes more bytes, and gives what became ready.
  Uint8List add(List<int> bytes) {
    final all = Uint8List(_rest.length + bytes.length)
      ..setAll(0, _rest)
      ..setAll(_rest.length, bytes);
    final ready = _ready(all.length);
    final output = _through(all, ready);
    _rest = all.sublist(ready);
    return output;
  }

  Uint8List _through(Uint8List bytes, int length) {
    final from = ByteData.sublistView(bytes);
    final output = Uint8List(length);
    final to = ByteData.sublistView(output);
    final block = Uint32List(4);
    for (var at = 0; at < length; at += 16) {
      for (var i = 0; i < 4; i++) {
        block[i] = from.getUint32(at + 4 * i);
      }
      _run(block);
      for (var i = 0; i < 4; i++) {
        to.setUint32(at + 4 * i, block[i]);
      }
    }
    return output;
  }
}

Uint32List _block(List<int> iv) {
  if (iv.length != 16) throw const CryptoFailure('iv length');
  final bytes = ByteData.sublistView(Uint8List.fromList(iv));
  return Uint32List.fromList([
    for (var i = 0; i < 16; i += 4) bytes.getUint32(i),
  ]);
}
