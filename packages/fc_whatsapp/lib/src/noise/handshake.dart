import 'dart:typed_data';

import '../api/closed.dart';
import '../crypto/primitives.dart';
import '../proto/handshake_messages.dart';
import '../proto/proto_reader.dart';
import 'noise_state.dart';
import 'server_certificate.dart';

/// The start of a connection, on our side: three messages, after which both sides
/// know who the other one is and share two keys.
///
/// It is good for one connection.
final class ClientHandshake {
  /// [ephemeral] is a new pair of keys for this connection, and [rootKey] another
  /// one than that of WhatsApp only in a test.
  ClientHandshake({CurveKeyPair? ephemeral, Uint8List? rootKey})
    : _ephemeral = ephemeral ?? CurveKeyPair.generate(),
      _rootKey = rootKey ?? whatsAppRootKey {
    _state.mixHash(_ephemeral.publicKey);
  }

  /// How long the frame with the answer of the server may be. The real one has a
  /// few hundred bytes.
  static const maxAnswerBytes = 64 * 1024;

  final CurveKeyPair _ephemeral;
  final Uint8List _rootKey;
  final NoiseState _state = NoiseState();
  bool _isDone = false;

  /// The first bytes of the connection. [routingInfo] is what the server gave the
  /// last time, so that the connection ends at the same place again.
  Uint8List hello({Uint8List? routingInfo}) {
    final frame = frameOf(
      HandshakeMessage(
        clientHello: ClientHello(ephemeral: _ephemeral.publicKey),
      ).toBytes(),
    );
    return Uint8List.fromList([
      if (routingInfo != null && routingInfo.isNotEmpty) ...[
        ...[0x45, 0x44, 0, 1],
        ...frameOf(routingInfo),
      ],
      ...noisePrologue,
      ...frame,
    ]);
  }

  /// Checks the first [frame] of the server, and gives the last message of the
  /// handshake and what encrypts from then on.
  ///
  /// [noiseKey] is the pair by which the server knows this device, and [payload]
  /// the bytes of the `ClientPayload`. Neither leaves the phone unless the server
  /// proved to be WhatsApp. Otherwise this throws a [WaClosed] with
  /// [WaEnd.notWhatsApp].
  (Uint8List, NoiseTransport) finish(
    Uint8List frame, {
    required CurveKeyPair noiseKey,
    required Uint8List payload,
  }) {
    // Going on after a failure would use a key with a number twice.
    if (_isDone) throw StateError('The handshake is over');
    _isDone = true;
    final ServerHello? hello;
    try {
      hello = HandshakeMessage.read(ProtoReader(frame)).serverHello;
      if (hello == null || !_check(hello)) {
        throw const WaClosed(WaEnd.notWhatsApp);
      }
      final encryptedStatic = _state.encrypt(noiseKey.publicKey);
      _state.mixKey(x25519(noiseKey.privateKey, hello.ephemeral));
      final last = HandshakeMessage(
        clientFinish: ClientFinish(
          encryptedStatic: encryptedStatic,
          payload: _state.encrypt(payload),
        ),
      );
      return (frameOf(last.toBytes()), _state.split(isClient: true));
    } on FormatException {
      throw const WaClosed(WaEnd.notWhatsApp);
    } on CryptoFailure {
      throw const WaClosed(WaEnd.notWhatsApp);
    }
  }

  bool _check(ServerHello hello) {
    _state
      ..mixHash(hello.ephemeral)
      ..mixKey(x25519(_ephemeral.privateKey, hello.ephemeral));
    final serverKey = _state.decrypt(hello.encryptedStatic);
    _state.mixKey(x25519(_ephemeral.privateKey, serverKey));
    final chain = _state.decrypt(hello.payload);
    return provesServer(chain, serverKey, rootKey: _rootKey);
  }
}
