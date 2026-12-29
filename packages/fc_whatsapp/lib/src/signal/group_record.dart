import 'dart:math';
import 'dart:typed_data';

import '../crypto/primitives.dart';
import '../proto/proto_reader.dart';
import '../proto/proto_writer.dart';
import 'chain.dart';
import 'signal_failure.dart';
import 'signal_messages.dart';

/// One key with which one device writes to one group. All others follow the same
/// chain, and the signature tells them that it was that device.
final class GroupKey {
  GroupKey._(this.id, this._chain, this._publicKey, this._privateKey);

  factory GroupKey.generate() {
    final signing = CurveKeyPair.generate();
    return GroupKey._(
      Random.secure().nextInt(0x7fffffff) + 1,
      KeyChain(randomBytes(32), 0),
      signing.publicKey,
      signing.privateKey,
    );
  }

  GroupKey.received(SenderKeyDistribution message)
    : this._(
        message.keyId,
        KeyChain(message.chainKey, message.iteration),
        message.signingKey,
        null,
      );

  factory GroupKey._read(ProtoReader reader) {
    var id = 0;
    Uint8List? chainKey;
    var index = 0;
    Uint8List? publicKey;
    Uint8List? privateKey;
    var number = 0;
    final skipped = <int, Uint8List>{};
    while (reader.moveNext()) {
      switch (reader.field) {
        case 1:
          id = reader.uint32();
        case 2:
          chainKey = reader.bytes();
        case 3:
          index = reader.uint32();
        case 4:
          publicKey = reader.bytes();
        case 5:
          privateKey = reader.bytes();
        case 6:
          number = reader.uint32();
        case 7:
          skipped[number] = reader.bytes();
      }
    }
    return GroupKey._(
      id,
      KeyChain(chainKey!, index, skipped),
      publicKey!,
      privateKey,
    );
  }

  final int id;
  final KeyChain _chain;
  final Uint8List _publicKey;

  /// Only for a key of this device.
  final Uint8List? _privateKey;

  bool get isOurs => _privateKey != null;

  /// What lets others read the messages from now on.
  SenderKeyDistribution distribution() => SenderKeyDistribution(
    keyId: id,
    iteration: _chain.index,
    chainKey: _chain.key,
    signingKey: _publicKey,
  );

  SenderKeyMessage encrypt(Uint8List plaintext) {
    final iteration = _chain.index;
    final (key, iv) = _cipher(_chain.take());
    return SenderKeyMessage.create(
      keyId: id,
      iteration: iteration,
      ciphertext: aesCbcEncrypt(plaintext, key, iv),
      signingKey: _privateKey!,
    );
  }

  /// Throws a [SignalFailure], and leaves everything as it was then.
  Uint8List decrypt(SenderKeyMessage message) {
    if (!message.isSignedBy(_publicKey)) {
      throw const SignalFailure(SignalTrouble.damaged);
    }
    final (messageKey, useIt) = _chain.peek(message.iteration);
    final (key, iv) = _cipher(messageKey);
    final Uint8List plaintext;
    try {
      plaintext = aesCbcDecrypt(message.ciphertext, key, iv);
    } on CryptoFailure {
      throw const SignalFailure(SignalTrouble.damaged);
    }
    useIt();
    return plaintext;
  }

  /// Whether [message] is about this key. It may bring a gap that is too wide to
  /// a close, but it never leads back, or old messages could come again.
  bool follow(SenderKeyDistribution message) {
    if (message.keyId != id ||
        !constantTimeEquals(message.signingKey, _publicKey)) {
      return false;
    }
    if (message.iteration - _chain.index > maxSkipped) {
      _chain
        ..key = message.chainKey
        ..index = message.iteration;
    }
    return true;
  }

  Uint8List _toBytes() {
    final writer = ProtoWriter()
      ..integer(1, id)
      ..bytes(2, _chain.key)
      ..integer(3, _chain.index)
      ..bytes(4, _publicKey)
      ..bytes(5, _privateKey);
    _chain.writeSkipped(writer, 6);
    return writer.toBytes();
  }

  static (Uint8List key, Uint8List iv) _cipher(Uint8List messageKey) {
    final keys = hkdf(messageKey, info: 'WhisperGroup', length: 48);
    return (keys.sublist(16), keys.sublist(0, 16));
  }
}

/// The last keys of one device for one group, the newest first.
final class GroupRecord {
  GroupRecord([List<GroupKey>? keys]) : _keys = keys ?? [];

  factory GroupRecord.read(Uint8List bytes) {
    final reader = ProtoReader(bytes);
    final keys = <GroupKey>[];
    while (reader.moveNext()) {
      if (reader.field == 1) keys.add(GroupKey._read(reader.message()));
    }
    return GroupRecord(keys);
  }

  static const maxKeys = 5;

  final List<GroupKey> _keys;

  /// The key of this device.
  GroupKey? get ours => _keys.where((key) => key.isOurs).firstOrNull;

  int get length => _keys.length;

  void add(GroupKey key) => _keys
    ..removeWhere((old) => old.id == key.id)
    ..insert(0, key);

  void receive(SenderKeyDistribution message) {
    if (!_keys.any((key) => key.follow(message))) {
      add(GroupKey.received(message));
    }
  }

  /// Takes over the keys of [other] that are not here.
  void append(GroupRecord other) => _keys.addAll(
    other._keys
        .where((key) => !_keys.any((mine) => mine.id == key.id))
        .toList(),
  );

  /// Throws a [SignalFailure].
  Uint8List decrypt(SenderKeyMessage message) {
    for (final key in _keys) {
      if (key.id == message.keyId) return key.decrypt(message);
    }
    throw const SignalFailure(SignalTrouble.noGroupKey);
  }

  Uint8List toBytes() {
    if (_keys.length > maxKeys) _keys.removeRange(maxKeys, _keys.length);
    limitSkipped(_keys.reversed.map((key) => key._chain));
    final writer = ProtoWriter();
    for (final key in _keys) {
      writer.bytes(1, key._toBytes());
    }
    return writer.toBytes();
  }
}
