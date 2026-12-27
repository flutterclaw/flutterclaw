import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'byte_reader.dart';

/// The password is wrong, or the first piece of the file is damaged.
final class WrongPassword implements Exception {
  const WrongPassword();

  @override
  String toString() => 'The password does not open the file';
}

/// How expensive it is to try a password.
final class KeyCost {
  const KeyCost({this.memoryKiB = 64 * 1024, this.passes = 2});

  final int memoryKiB;
  final int passes;
}

/// Encrypts a stream with a password.
///
/// The file starts with [sealMark], a version, the cost of the key and a random
/// salt. The key is made with Argon2id. The content follows in pieces of 64 KiB,
/// each encrypted with ChaCha20-Poly1305, which in Dart is three times as fast as
/// AES. The nonce of a piece is its number and whether it is the last one, and the
/// head is authenticated with every piece, so nobody can change, reorder, repeat
/// or cut off anything without notice. No nonce is used twice, because every file
/// has another salt and so another key.
Stream<List<int>> seal(
  Stream<List<int>> plain, {
  required String password,
  KeyCost cost = const KeyCost(),
  Random? random,
}) async* {
  final source = random ?? Random.secure();
  final head = Uint8List(_headLength)
    ..setAll(0, sealMark)
    ..[8] = _version;
  ByteData.sublistView(head)
    ..setUint32(9, cost.memoryKiB)
    ..setUint32(13, cost.passes);
  for (var i = 17; i < _headLength; i++) {
    head[i] = source.nextInt(256);
  }
  yield head;

  final key = await _keyOf(password, cost, head.sublist(17));
  final input = ByteReader(plain);
  try {
    var piece = await input.takeUpTo(_piece);
    for (var number = 0; ; number++) {
      final next = piece.length < _piece
          ? Uint8List(0)
          : await input.takeUpTo(_piece);
      final isLast = next.isEmpty;
      final box = await _cipher.encrypt(
        piece,
        secretKey: key,
        nonce: _nonceOf(number, isLast: isLast),
        aad: head,
      );
      yield box.cipherText;
      yield box.mac.bytes;
      if (isLast) return;
      piece = next;
    }
  } finally {
    await input.close();
  }
}

/// The reverse of [seal]. Throws [WrongPassword], and a [FormatException] when
/// the file is damaged or was cut off.
Stream<List<int>> unseal(ByteReader input, {required String password}) async* {
  final head = await input.take(_headLength);
  if (!isSealed(head)) throw const FormatException('Not a backup');
  if (head[8] != _version) throw const NewerSeal();
  final numbers = ByteData.sublistView(head);
  final cost = KeyCost(
    memoryKiB: numbers.getUint32(9),
    passes: numbers.getUint32(13),
  );
  // A file from a stranger must not use up the memory of the phone.
  if (cost.memoryKiB < 8 ||
      cost.memoryKiB > 256 * 1024 ||
      cost.passes < 1 ||
      cost.passes > 16) {
    throw const FormatException('The key is out of bounds');
  }
  final key = await _keyOf(password, cost, head.sublist(17));
  var piece = await input.takeUpTo(_piece + _macLength);
  for (var number = 0; ; number++) {
    if (piece.length < _macLength) {
      throw const FormatException('The end is missing');
    }
    final next = piece.length < _piece + _macLength
        ? Uint8List(0)
        : await input.takeUpTo(_piece + _macLength);
    final isLast = next.isEmpty;
    final split = piece.length - _macLength;
    try {
      yield await _cipher.decrypt(
        SecretBox(
          Uint8List.sublistView(piece, 0, split),
          nonce: _nonceOf(number, isLast: isLast),
          mac: Mac(piece.sublist(split)),
        ),
        secretKey: key,
        aad: head,
      );
    } on SecretBoxAuthenticationError {
      throw number == 0
          ? const WrongPassword()
          : const FormatException('A piece is damaged');
    }
    if (isLast) return;
    piece = next;
  }
}

/// A later version of the app has encrypted the file.
final class NewerSeal implements Exception {
  const NewerSeal();
}

final List<int> sealMark = List.unmodifiable(ascii.encode('FCBACKUP'));

/// Whether [start] is the beginning of a file made by [seal].
bool isSealed(List<int> start) {
  if (start.length < sealMark.length) return false;
  for (final (index, byte) in sealMark.indexed) {
    if (start[index] != byte) return false;
  }
  return true;
}

const int _version = 1;
const int _headLength = 33;
const int _piece = 64 * 1024;
const int _macLength = 16;
final Cipher _cipher = Chacha20.poly1305Aead();

Future<SecretKey> _keyOf(String password, KeyCost cost, List<int> salt) =>
    Argon2id(
      parallelism: 1,
      memory: cost.memoryKiB,
      iterations: cost.passes,
      hashLength: 32,
    ).deriveKey(secretKey: SecretKey(utf8.encode(password)), nonce: salt);

Uint8List _nonceOf(int number, {required bool isLast}) {
  final nonce = Uint8List(12);
  ByteData.sublistView(nonce).setUint64(3, number);
  nonce[11] = isLast ? 1 : 0;
  return nonce;
}
