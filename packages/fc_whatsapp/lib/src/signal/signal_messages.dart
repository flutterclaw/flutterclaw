import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../crypto/primitives.dart';
import '../crypto/xeddsa.dart';
import '../proto/proto_reader.dart';
import '../proto/proto_writer.dart';
import 'signal_failure.dart';

/// The third version of the protocol, both as the version of the message and as
/// the highest one that the sender knows.
const _version = 0x33;

const _macLength = 8;
const _signatureLength = 64;

/// One message of a session: the version, the fields, and 8 bytes that prove who
/// wrote it.
@immutable
final class SignalMessage {
  const SignalMessage._({
    required this.ratchetKey,
    required this.counter,
    required this.previousCounter,
    required this.ciphertext,
    required this.bytes,
  });

  factory SignalMessage.create({
    required Uint8List ratchetKey,
    required int counter,
    required int previousCounter,
    required Uint8List ciphertext,
    required Uint8List macKey,
    required Uint8List sender,
    required Uint8List receiver,
  }) {
    final fields = ProtoWriter()
      ..bytes(1, toSignalKey(ratchetKey))
      ..integer(2, counter)
      ..integer(3, previousCounter)
      ..bytes(4, ciphertext);
    final body = _versioned(fields);
    return SignalMessage._(
      ratchetKey: ratchetKey,
      counter: counter,
      previousCounter: previousCounter,
      ciphertext: ciphertext,
      bytes: _joined(body, _mac(macKey, sender, receiver, body)),
    );
  }

  factory SignalMessage.read(Uint8List bytes) => _reading(() {
    final reader = _open(bytes, end: _macLength);
    Uint8List? ratchetKey;
    int? counter;
    var previousCounter = 0;
    Uint8List? ciphertext;
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          ratchetKey = fromSignalKey(reader.bytes());
        case 2:
          counter = reader.uint32();
        case 3:
          previousCounter = reader.uint32();
        case 4:
          ciphertext = reader.bytes();
      }
    }
    return SignalMessage._(
      ratchetKey: _needed(ratchetKey),
      counter: _needed(counter),
      previousCounter: previousCounter,
      ciphertext: _needed(ciphertext),
      bytes: bytes,
    );
  });

  /// Public keys have 32 bytes here, without their type.
  final Uint8List ratchetKey;
  final int counter;
  final int previousCounter;
  final Uint8List ciphertext;

  /// The whole message.
  final Uint8List bytes;

  bool isFrom({
    required Uint8List macKey,
    required Uint8List sender,
    required Uint8List receiver,
  }) {
    final end = bytes.length - _macLength;
    return constantTimeEquals(
      _mac(macKey, sender, receiver, Uint8List.sublistView(bytes, 0, end)),
      Uint8List.sublistView(bytes, end),
    );
  }

  static Uint8List _mac(
    Uint8List key,
    Uint8List sender,
    Uint8List receiver,
    Uint8List body,
  ) => hmacSha256(key, [
    ...toSignalKey(sender),
    ...toSignalKey(receiver),
    ...body,
  ]).sublist(0, _macLength);
}

/// The first messages of a session, which bring along what the other side needs
/// to begin it too.
@immutable
final class PreKeySignalMessage {
  const PreKeySignalMessage({
    required this.registrationId,
    required this.signedPreKeyId,
    required this.baseKey,
    required this.identityKey,
    required this.message,
    this.preKeyId,
  });

  factory PreKeySignalMessage.read(Uint8List bytes) => _reading(() {
    final reader = _open(bytes);
    var registrationId = 0;
    int? preKeyId;
    int? signedPreKeyId;
    Uint8List? baseKey;
    Uint8List? identityKey;
    Uint8List? message;
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          preKeyId = reader.uint32();
        case 2:
          baseKey = fromSignalKey(reader.bytes());
        case 3:
          identityKey = fromSignalKey(reader.bytes());
        case 4:
          message = reader.bytes();
        case 5:
          registrationId = reader.uint32();
        case 6:
          signedPreKeyId = reader.uint32();
      }
    }
    return PreKeySignalMessage(
      registrationId: registrationId,
      preKeyId: preKeyId,
      signedPreKeyId: _needed(signedPreKeyId),
      baseKey: _needed(baseKey),
      identityKey: _needed(identityKey),
      message: SignalMessage.read(_needed(message)),
    );
  });

  final int registrationId;

  /// Null when the server had none left. Zero is an id like any other.
  final int? preKeyId;
  final int signedPreKeyId;
  final Uint8List baseKey;
  final Uint8List identityKey;
  final SignalMessage message;

  Uint8List toBytes() => _versioned(
    ProtoWriter()
      ..integer(1, preKeyId)
      ..bytes(2, toSignalKey(baseKey))
      ..bytes(3, toSignalKey(identityKey))
      ..bytes(4, message.bytes)
      ..integer(5, registrationId)
      ..integer(6, signedPreKeyId),
  );
}

/// One message to a group, signed by the device that wrote it.
@immutable
final class SenderKeyMessage {
  const SenderKeyMessage._({
    required this.keyId,
    required this.iteration,
    required this.ciphertext,
    required this.bytes,
  });

  factory SenderKeyMessage.create({
    required int keyId,
    required int iteration,
    required Uint8List ciphertext,
    required Uint8List signingKey,
  }) {
    final body = _versioned(
      ProtoWriter()
        ..integer(1, keyId)
        ..integer(2, iteration)
        ..bytes(3, ciphertext),
    );
    return SenderKeyMessage._(
      keyId: keyId,
      iteration: iteration,
      ciphertext: ciphertext,
      bytes: _joined(body, xeddsaSign(signingKey, body)),
    );
  }

  factory SenderKeyMessage.read(Uint8List bytes) => _reading(() {
    final reader = _open(bytes, end: _signatureLength);
    int? keyId;
    int? iteration;
    Uint8List? ciphertext;
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          keyId = reader.uint32();
        case 2:
          iteration = reader.uint32();
        case 3:
          ciphertext = reader.bytes();
      }
    }
    return SenderKeyMessage._(
      keyId: _needed(keyId),
      iteration: _needed(iteration),
      ciphertext: _needed(ciphertext),
      bytes: bytes,
    );
  });

  final int keyId;
  final int iteration;
  final Uint8List ciphertext;
  final Uint8List bytes;

  bool isSignedBy(Uint8List publicKey) {
    final end = bytes.length - _signatureLength;
    return xeddsaVerify(
      publicKey,
      Uint8List.sublistView(bytes, 0, end),
      Uint8List.sublistView(bytes, end),
    );
  }
}

/// The key of a device for a group, which it sends to each other device alone.
@immutable
final class SenderKeyDistribution {
  const SenderKeyDistribution({
    required this.keyId,
    required this.iteration,
    required this.chainKey,
    required this.signingKey,
  });

  factory SenderKeyDistribution.read(Uint8List bytes) => _reading(() {
    final reader = _open(bytes);
    int? keyId;
    int? iteration;
    Uint8List? chainKey;
    Uint8List? signingKey;
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          keyId = reader.uint32();
        case 2:
          iteration = reader.uint32();
        case 3:
          chainKey = reader.bytes();
        case 4:
          signingKey = fromSignalKey(reader.bytes());
      }
    }
    if (chainKey?.length != 32) throw const FormatException();
    return SenderKeyDistribution(
      keyId: _needed(keyId),
      iteration: _needed(iteration),
      chainKey: chainKey!,
      signingKey: _needed(signingKey),
    );
  });

  final int keyId;
  final int iteration;
  final Uint8List chainKey;
  final Uint8List signingKey;

  Uint8List toBytes() => _versioned(
    ProtoWriter()
      ..integer(1, keyId)
      ..integer(2, iteration)
      ..bytes(3, chainKey)
      ..bytes(4, toSignalKey(signingKey)),
  );
}

/// The fields between the version and the last [end] bytes.
ProtoReader _open(Uint8List bytes, {int end = 0}) {
  if (bytes.length <= 1 + end) throw const FormatException();
  if (bytes.first >> 4 != _version >> 4) {
    throw const SignalFailure(SignalTrouble.unsupported);
  }
  return ProtoReader(Uint8List.sublistView(bytes, 1, bytes.length - end));
}

T _needed<T extends Object>(T? value) =>
    value ?? (throw const FormatException());

/// Whatever is wrong with a message from outside is one failure.
T _reading<T>(T Function() read) {
  try {
    return read();
  } on FormatException {
    throw const SignalFailure(SignalTrouble.damaged);
  } on CryptoFailure {
    throw const SignalFailure(SignalTrouble.damaged);
  }
}

Uint8List _versioned(ProtoWriter fields) =>
    _joined(const [_version], fields.toBytes());

Uint8List _joined(List<int> a, List<int> b) => Uint8List(a.length + b.length)
  ..setAll(0, a)
  ..setAll(a.length, b);
