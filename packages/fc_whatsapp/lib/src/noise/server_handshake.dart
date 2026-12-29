import 'dart:typed_data';

import '../crypto/primitives.dart';
import '../crypto/xeddsa.dart';
import '../proto/handshake_messages.dart';
import '../proto/proto_reader.dart';
import 'noise_state.dart';

/// The other side of a `ClientHandshake`, for a server in a test. Nothing in the
/// app itself uses it.
final class ServerHandshake {
  ServerHandshake({
    required this.serverKey,
    required this.certificates,
    CurveKeyPair? ephemeral,
  }) : _ephemeral = ephemeral ?? CurveKeyPair.generate();

  final CurveKeyPair serverKey;

  /// The bytes of the chain it shows, right or not.
  final Uint8List certificates;
  final CurveKeyPair _ephemeral;
  final NoiseState _state = NoiseState();

  /// The answer to the first [frame] of a client, which comes after the bytes
  /// that begin the connection.
  Uint8List answer(Uint8List frame) {
    final hello = HandshakeMessage.read(ProtoReader(frame)).clientHello!;
    _state
      ..mixHash(hello.ephemeral)
      ..mixHash(_ephemeral.publicKey)
      ..mixKey(x25519(_ephemeral.privateKey, hello.ephemeral));
    final encryptedStatic = _state.encrypt(serverKey.publicKey);
    _state.mixKey(x25519(serverKey.privateKey, hello.ephemeral));
    return frameOf(
      HandshakeMessage(
        serverHello: ServerHello(
          ephemeral: _ephemeral.publicKey,
          encryptedStatic: encryptedStatic,
          payload: _state.encrypt(certificates),
        ),
      ).toBytes(),
    );
  }

  /// Reads the second [frame] of a client: its key, the bytes of its
  /// `ClientPayload`, and what encrypts from then on.
  (Uint8List, Uint8List, NoiseTransport) accept(Uint8List frame) {
    final finish = HandshakeMessage.read(ProtoReader(frame)).clientFinish!;
    final clientKey = _state.decrypt(finish.encryptedStatic);
    _state.mixKey(x25519(_ephemeral.privateKey, clientKey));
    final payload = _state.decrypt(finish.payload);
    return (clientKey, payload, _state.split(isClient: false));
  }
}

/// The chain that proves that [serverKey] belongs to whoever has [root]. A test
/// makes one with something wrong by giving the other values.
Uint8List certificatesFor(
  Uint8List serverKey, {
  required CurveKeyPair root,
  int intermediateIssuer = 0,
  int leafIssuer = 3,
}) {
  final intermediate = CurveKeyPair.generate();
  Certificate signed(CertificateDetails details, CurveKeyPair issuer) {
    final bytes = details.toBytes();
    return Certificate(
      details: bytes,
      signature: xeddsaSign(issuer.privateKey, bytes),
    );
  }

  return CertificateChain(
    leaf: signed(
      CertificateDetails(serial: 7, issuerSerial: leafIssuer, key: serverKey),
      intermediate,
    ),
    intermediate: signed(
      CertificateDetails(
        serial: 3,
        issuerSerial: intermediateIssuer,
        key: intermediate.publicKey,
      ),
      root,
    ),
  ).toBytes();
}
