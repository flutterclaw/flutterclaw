import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../crypto/primitives.dart';
import '../proto/proto_reader.dart';
import '../proto/proto_writer.dart';
import 'chain.dart';
import 'signal_failure.dart';
import 'signal_messages.dart';

/// What the other side needs to begin the session. It goes with every message
/// until the first answer shows that it arrived.
@immutable
final class PendingPreKey {
  const PendingPreKey({required this.signedPreKeyId, this.preKeyId});

  final int signedPreKeyId;
  final int? preKeyId;
}

/// The messages of the other side that were made with one of its ratchet keys.
final class ReceiverChain {
  ReceiverChain(this.ratchetKey, this.chain);

  final Uint8List ratchetKey;
  final KeyChain chain;
}

/// One session after the specification "The Double Ratchet Algorithm" of Signal,
/// with the constants of version 3.
///
/// Nothing changes when a message turns out to be wrong.
final class SessionState {
  SessionState({
    required this.remoteIdentity,
    required this.remoteRegistrationId,
    required this.baseKey,
    required this._rootKey,
    required this._ratchet,
    required this._sending,
    this.pending,
    this._previousCounter = 0,
    List<ReceiverChain>? receiving,
  }) : _receiving = receiving ?? [];

  factory SessionState.read(ProtoReader reader) {
    Uint8List? remoteIdentity;
    var remoteRegistrationId = 0;
    Uint8List? baseKey;
    Uint8List? rootKey;
    Uint8List? ratchet;
    KeyChain? sending;
    int? signedPreKeyId;
    int? preKeyId;
    var previousCounter = 0;
    final receiving = <ReceiverChain>[];
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          remoteIdentity = reader.bytes();
        case 2:
          remoteRegistrationId = reader.uint32();
        case 3:
          baseKey = reader.bytes();
        case 4:
          rootKey = reader.bytes();
        case 5:
          ratchet = reader.bytes();
        case 6:
          sending = _readChain(reader.message()).$2;
        case 7:
          signedPreKeyId = reader.uint32();
        case 8:
          preKeyId = reader.uint32();
        case 9:
          previousCounter = reader.uint32();
        case 10:
          final (ratchetKey, chain) = _readChain(reader.message());
          receiving.add(ReceiverChain(ratchetKey, chain));
      }
    }
    return SessionState(
      remoteIdentity: remoteIdentity!,
      remoteRegistrationId: remoteRegistrationId,
      baseKey: baseKey!,
      rootKey: rootKey!,
      ratchet: CurveKeyPair.fromPrivate(ratchet!),
      sending: sending!,
      previousCounter: previousCounter,
      receiving: receiving,
      pending: signedPreKeyId == null
          ? null
          : PendingPreKey(signedPreKeyId: signedPreKeyId, preKeyId: preKeyId),
    );
  }

  /// How many ratchet keys of the other side are remembered. Late messages of
  /// older ones cannot be read.
  static const maxReceiverChains = 5;

  final Uint8List remoteIdentity;
  final int remoteRegistrationId;

  /// The key with which one side began the session. It tells sessions apart.
  final Uint8List baseKey;
  PendingPreKey? pending;

  Uint8List _rootKey;
  CurveKeyPair _ratchet;
  KeyChain _sending;
  int _previousCounter;

  /// Newest last.
  final List<ReceiverChain> _receiving;

  /// The oldest first.
  Iterable<KeyChain> get receivingChains =>
      _receiving.map((receiver) => receiver.chain);

  /// Whether a message with [ratchetKey] can only belong to this session.
  bool knows(Uint8List ratchetKey) => _chainOf(ratchetKey) != null;

  SignalMessage encrypt(Uint8List plaintext, Uint8List localIdentity) {
    final counter = _sending.index;
    final keys = _MessageKeys(_sending.take());
    return SignalMessage.create(
      ratchetKey: _ratchet.publicKey,
      counter: counter,
      previousCounter: _previousCounter,
      ciphertext: aesCbcEncrypt(plaintext, keys.cipherKey, keys.iv),
      macKey: keys.macKey,
      sender: localIdentity,
      receiver: remoteIdentity,
    );
  }

  /// Throws a [SignalFailure], and leaves everything as it was then.
  Uint8List decrypt(SignalMessage message, Uint8List localIdentity) {
    final known = _chainOf(message.ratchetKey);
    final Uint8List rootKey;
    final KeyChain chain;
    if (known == null) {
      (rootKey, chain) = nextRoot(_rootKey, _ratchet, message.ratchetKey);
    } else {
      rootKey = _rootKey;
      chain = known.chain;
    }
    final (messageKey, useIt) = chain.peek(message.counter);
    final keys = _MessageKeys(messageKey);
    if (!message.isFrom(
      macKey: keys.macKey,
      sender: remoteIdentity,
      receiver: localIdentity,
    )) {
      throw const SignalFailure(SignalTrouble.damaged);
    }
    final Uint8List plaintext;
    try {
      plaintext = aesCbcDecrypt(message.ciphertext, keys.cipherKey, keys.iv);
    } on CryptoFailure {
      throw const SignalFailure(SignalTrouble.damaged);
    }
    if (known == null) _turn(message.ratchetKey, rootKey, chain);
    useIt();
    pending = null;
    return plaintext;
  }

  /// The other side answered with a new key, so this side makes a new one too.
  void _turn(Uint8List ratchetKey, Uint8List rootKey, KeyChain chain) {
    final ratchet = CurveKeyPair.generate();
    final (nextRootKey, sending) = nextRoot(rootKey, ratchet, ratchetKey);
    _receiving.add(ReceiverChain(ratchetKey, chain));
    if (_receiving.length > maxReceiverChains) _receiving.removeAt(0);
    // The number of the last message, not how many there were.
    _previousCounter = _sending.index > 0 ? _sending.index - 1 : 0;
    _rootKey = nextRootKey;
    _ratchet = ratchet;
    _sending = sending;
  }

  void write(ProtoWriter writer) {
    writer
      ..bytes(1, remoteIdentity)
      ..integer(2, remoteRegistrationId)
      ..bytes(3, baseKey)
      ..bytes(4, _rootKey)
      ..bytes(5, _ratchet.privateKey)
      ..bytes(6, _chainBytes(null, _sending))
      ..integer(7, pending?.signedPreKeyId)
      ..integer(8, pending?.preKeyId)
      ..integer(9, _previousCounter);
    for (final ReceiverChain(:ratchetKey, :chain) in _receiving) {
      writer.bytes(10, _chainBytes(ratchetKey, chain));
    }
  }

  ReceiverChain? _chainOf(Uint8List ratchetKey) {
    for (final chain in _receiving) {
      if (constantTimeEquals(chain.ratchetKey, ratchetKey)) return chain;
    }
    return null;
  }

  static Uint8List _chainBytes(Uint8List? ratchetKey, KeyChain chain) {
    final writer = ProtoWriter()
      ..bytes(1, ratchetKey)
      ..bytes(2, chain.key)
      ..integer(3, chain.index);
    chain.writeSkipped(writer, 4);
    return writer.toBytes();
  }

  static (Uint8List, KeyChain) _readChain(ProtoReader reader) {
    var ratchetKey = Uint8List(0);
    var key = Uint8List(0);
    var index = 0;
    var number = 0;
    final skipped = <int, Uint8List>{};
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          ratchetKey = reader.bytes();
        case 2:
          key = reader.bytes();
        case 3:
          index = reader.uint32();
        case 4:
          number = reader.uint32();
        case 5:
          skipped[number] = reader.bytes();
      }
    }
    return (ratchetKey, KeyChain(key, index, skipped));
  }
}

/// The step from one ratchet key to the next: a new root key, and the chain of the
/// messages that go with the new ratchet key.
(Uint8List, KeyChain) nextRoot(
  Uint8List rootKey,
  CurveKeyPair ours,
  Uint8List theirs,
) {
  final Uint8List shared;
  try {
    shared = x25519(ours.privateKey, theirs);
  } on CryptoFailure {
    throw const SignalFailure(SignalTrouble.damaged);
  }
  final keys = hkdf(shared, salt: rootKey, info: 'WhisperRatchet', length: 64);
  return (keys.sublist(0, 32), KeyChain(keys.sublist(32), 0));
}

final class _MessageKeys {
  factory _MessageKeys(Uint8List messageKey) =>
      _MessageKeys._(hkdf(messageKey, info: 'WhisperMessageKeys', length: 80));

  _MessageKeys._(this._keys);

  final Uint8List _keys;

  Uint8List get cipherKey => Uint8List.sublistView(_keys, 0, 32);
  Uint8List get macKey => Uint8List.sublistView(_keys, 32, 64);
  Uint8List get iv => Uint8List.sublistView(_keys, 64);
}
