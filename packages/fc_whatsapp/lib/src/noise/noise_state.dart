import 'dart:convert';
import 'dart:typed_data';

import '../crypto/primitives.dart';

/// How long the length of a frame can be, which has three bytes.
const maxFrameBytes = 0xffffff;

/// `WA`, the version of the protocol, and the version of the table of words.
final Uint8List noisePrologue = Uint8List.fromList([0x57, 0x41, 6, 3]);

/// Puts the length in front of [content].
Uint8List frameOf(Uint8List content) {
  final length = content.length;
  if (length > maxFrameBytes) {
    throw ArgumentError.value(length, 'length', 'Too long for a frame');
  }
  return Uint8List(3 + length)
    ..[0] = length >> 16
    ..[1] = length >> 8
    ..[2] = length
    ..setRange(3, 3 + length, content);
}

/// What both sides of a Noise handshake go through together: the hash of
/// everything that was said, and the key that each shared secret changes.
///
/// It follows "The Noise Protocol Framework", revision 34, for
/// `Noise_XX_25519_AESGCM_SHA256`, with the prologue of WhatsApp.
final class NoiseState {
  NoiseState() {
    mixHash(noisePrologue);
  }

  /// The name has 28 letters, which are filled up to the length of a hash.
  static final Uint8List _name = Uint8List(32)
    ..setAll(0, ascii.encode('Noise_XX_25519_AESGCM_SHA256'));

  Uint8List _hash = _name;
  Uint8List _chainingKey = _name;
  _Cipher? _cipher;

  void mixHash(Uint8List data) => _hash = sha256Of([..._hash, ...data]);

  void mixKey(Uint8List secret) {
    final keys = hkdf(secret, salt: _chainingKey, length: 64);
    _chainingKey = keys.sublist(0, 32);
    _cipher = _Cipher(keys.sublist(32));
  }

  Uint8List encrypt(Uint8List bytes) {
    final encrypted = _cipher!.encrypt(bytes, aad: _hash);
    mixHash(encrypted);
    return encrypted;
  }

  /// Throws a [CryptoFailure] when the other side has other keys or saw other
  /// messages.
  Uint8List decrypt(Uint8List bytes) {
    final decrypted = _cipher!.decrypt(bytes, aad: _hash);
    mixHash(bytes);
    return decrypted;
  }

  /// The end of the handshake, with a key for each direction.
  NoiseTransport split({required bool isClient}) {
    final keys = hkdf(const [], salt: _chainingKey, length: 64);
    final fromClient = _Cipher(keys.sublist(0, 32));
    final fromServer = _Cipher(keys.sublist(32));
    return isClient
        ? NoiseTransport._(fromClient, fromServer)
        : NoiseTransport._(fromServer, fromClient);
  }
}

/// Encrypts and decrypts frames after the handshake.
///
/// Each direction counts its frames, and both sides have to count the same. So
/// what [seal] gives must go out in the order of the calls, and what arrives must
/// go into [open] in its order. Neither of them waits for anything in between.
final class NoiseTransport {
  NoiseTransport._(this._sending, this._receiving);

  final _Cipher _sending;
  final _Cipher _receiving;
  bool _isBroken = false;

  /// The frame with [content], with its length and ready to be sent.
  Uint8List seal(Uint8List content) {
    if (content.length > maxFrameBytes - _tagLength) {
      throw ArgumentError.value(content.length, 'length', 'Too long to send');
    }
    return frameOf(_sending.encrypt(content));
  }

  /// The content of a frame from a `FrameReader`.
  ///
  /// Throws a [CryptoFailure] when it is not from the server or not the next one,
  /// and from then on for every frame: the connection is of no use any more.
  Uint8List open(Uint8List frame) {
    if (_isBroken) throw const CryptoFailure('order of frames');
    try {
      return _receiving.decrypt(frame);
    } on CryptoFailure {
      _isBroken = true;
      rethrow;
    }
  }
}

const _tagLength = 16;

final class _Cipher {
  _Cipher(this._key);

  final Uint8List _key;
  int _count = 0;

  Uint8List encrypt(Uint8List bytes, {Uint8List? aad}) =>
      aesGcmEncrypt(bytes, _key, _nonce(), aad: aad ?? const []);

  Uint8List decrypt(Uint8List bytes, {Uint8List? aad}) =>
      aesGcmDecrypt(bytes, _key, _nonce(), aad: aad ?? const []);

  /// Eight zeros and the number of the frame. No number may come twice.
  Uint8List _nonce() {
    if (_count > 0xffffffff) throw const CryptoFailure('too many frames');
    final nonce = Uint8List(12);
    ByteData.sublistView(nonce).setUint32(8, _count++);
    return nonce;
  }
}
