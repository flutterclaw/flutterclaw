import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../crypto/primitives.dart';
import '../crypto/xeddsa.dart';
import 'chain.dart';
import 'session_state.dart';
import 'signal_failure.dart';
import 'signal_messages.dart';

/// The public keys of a device, with which anybody can begin a session while it
/// is not there. The server hands them out.
@immutable
final class PreKeyBundle {
  /// The keys may have their type in front or not. Throws a [SignalFailure] when
  /// one has the wrong form.
  factory PreKeyBundle({
    required int registrationId,
    required List<int> identityKey,
    required int signedPreKeyId,
    required List<int> signedPreKey,
    required List<int> signature,
    int? preKeyId,
    List<int>? preKey,
  }) {
    try {
      return PreKeyBundle._(
        registrationId: registrationId,
        identityKey: fromSignalKey(identityKey),
        signedPreKeyId: signedPreKeyId,
        signedPreKey: fromSignalKey(signedPreKey),
        signature: Uint8List.fromList(signature),
        preKeyId: preKey == null ? null : preKeyId,
        preKey: preKeyId == null || preKey == null
            ? null
            : fromSignalKey(preKey),
      );
    } on CryptoFailure {
      throw const SignalFailure(SignalTrouble.damaged);
    }
  }

  const PreKeyBundle._({
    required this.registrationId,
    required this.identityKey,
    required this.signedPreKeyId,
    required this.signedPreKey,
    required this.signature,
    required this.preKeyId,
    required this.preKey,
  });

  final int registrationId;
  final Uint8List identityKey;
  final int signedPreKeyId;
  final Uint8List signedPreKey;
  final Uint8List signature;

  /// Both null when the server had none left.
  final int? preKeyId;
  final Uint8List? preKey;
}

/// Begins a session with the device that published [bundle], after the
/// specification "The X3DH Key Agreement Protocol" of Signal. Throws a
/// [SignalFailure] when the bundle does not prove itself.
SessionState beginSession(CurveKeyPair identity, PreKeyBundle bundle) {
  if (!xeddsaVerify(
    bundle.identityKey,
    toSignalKey(bundle.signedPreKey),
    bundle.signature,
  )) {
    throw const SignalFailure(SignalTrouble.damaged);
  }
  final base = CurveKeyPair.generate();
  final preKey = bundle.preKey;
  final (rootKey, chainKey) = _agree([
    (identity, bundle.signedPreKey),
    (base, bundle.identityKey),
    (base, bundle.signedPreKey),
    if (preKey != null) (base, preKey),
  ]);
  final ratchet = CurveKeyPair.generate();
  final (nextRootKey, sending) = nextRoot(
    rootKey,
    ratchet,
    bundle.signedPreKey,
  );
  return SessionState(
    remoteIdentity: bundle.identityKey,
    remoteRegistrationId: bundle.registrationId,
    baseKey: base.publicKey,
    rootKey: nextRootKey,
    ratchet: ratchet,
    sending: sending,
    receiving: [ReceiverChain(bundle.signedPreKey, KeyChain(chainKey, 0))],
    pending: PendingPreKey(
      signedPreKeyId: bundle.signedPreKeyId,
      preKeyId: bundle.preKeyId,
    ),
  );
}

/// Makes the same session on the other side, from the first message and the
/// private keys that it names.
SessionState answerSession(
  CurveKeyPair identity,
  PreKeySignalMessage message, {
  required CurveKeyPair signedPreKey,
  required CurveKeyPair? preKey,
}) {
  final (rootKey, chainKey) = _agree([
    (signedPreKey, message.identityKey),
    (identity, message.baseKey),
    (signedPreKey, message.baseKey),
    if (preKey != null) (preKey, message.baseKey),
  ]);
  return SessionState(
    remoteIdentity: message.identityKey,
    remoteRegistrationId: message.registrationId,
    baseKey: message.baseKey,
    rootKey: rootKey,
    ratchet: signedPreKey,
    sending: KeyChain(chainKey, 0),
  );
}

/// The root key and the first chain key out of all the shared secrets.
(Uint8List, Uint8List) _agree(List<(CurveKeyPair, Uint8List)> pairs) {
  try {
    final keys = hkdf(
      [
        // 32 bytes that no key can begin with, as the specification asks.
        for (var i = 0; i < 32; i++) 0xff,
        for (final (ours, theirs) in pairs) ...x25519(ours.privateKey, theirs),
      ],
      info: 'WhisperText',
      length: 64,
    );
    return (keys.sublist(0, 32), keys.sublist(32));
  } on CryptoFailure {
    throw const SignalFailure(SignalTrouble.damaged);
  }
}
