import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../crypto/primitives.dart';
import '../noise/frame_reader.dart';
import '../noise/noise_state.dart';
import '../noise/server_handshake.dart';
import '../proto/client_payload.dart';
import '../proto/proto_reader.dart';
import '../wire/node.dart';
import '../wire/node_reader.dart';
import '../wire/node_writer.dart';
import 'fake_account.dart';

/// The side of the server of one connection.
final class FakeWaConnection {
  FakeWaConnection(
    this._socket, {
    required this._handshake,
    required this._onPayload,
    required this._onStanza,
    required this._onEnd,
  }) {
    _socket.listen(
      (data) => _receive(data! as Uint8List),
      onError: (Object _) {},
      onDone: _finish,
    );
  }

  /// The id of the last question of the server before it falls silent.
  static const String _lastWords = 'last-words';

  final WebSocket _socket;
  final ServerHandshake _handshake;
  final void Function(FakeWaConnection connection) _onPayload;
  final void Function(FakeWaConnection connection, WaNode stanza) _onStanza;
  final void Function(FakeWaConnection connection) _onEnd;
  final FrameReader _frames = FrameReader();
  final Completer<void> _done = Completer();
  final Completer<void> _lastRead = Completer();
  BytesBuilder? _start = BytesBuilder();
  bool _hasAnswered = false;
  bool _isClosing = false;
  NoiseTransport? _transport;

  /// What the client showed while it connected.
  late final Uint8List noiseKey;
  late final ClientPayload payload;
  Uint8List? routingInfo;

  /// Whom it belongs to: a linked device, or an attempt to link.
  FakeWaDevice? device;
  FakePending? pending;

  /// Everything it sent, in order.
  final List<WaNode> heard = [];

  /// Set it to have the server say nothing any more, like a network that is gone.
  bool isSilent = false;

  /// Does that, and completes when the client has read what was still on the way.
  /// With all that it reads the connection counts as alive, so the clock of a
  /// test may go on only then.
  Future<void> fallSilent() {
    send(
      const WaNode(
        'iq',
        attributes: {
          'id': _lastWords,
          'from': 's.whatsapp.net',
          'type': 'get',
          'xmlns': 'urn:xmpp:ping',
        },
      ),
    );
    isSilent = true;
    return _lastRead.future;
  }

  /// Whether the client believed the server, and told who it is.
  bool get hasPayload => _transport != null;

  bool get isOpen => !_done.isCompleted;
  Future<void> get done => _done.future;

  void send(WaNode stanza) {
    if (isSilent || !isOpen || _isClosing) return;
    _socket.add(_transport!.seal(encodeNode(stanza)));
  }

  /// Answers [query] with [children], or refuses it with the number [error].
  void answer(WaNode query, List<WaNode>? children, [int? error]) => send(
    WaNode(
      'iq',
      attributes: {
        'id': ?query['id'],
        'from': 's.whatsapp.net',
        'type': error == null ? 'result' : 'error',
      },
      children: error == null
          ? children
          : [
              WaNode('error', attributes: {'code': '$error'}),
            ],
    ),
  );

  /// Bytes in the place of a stanza.
  void sendRaw(Uint8List content) => _socket.add(_transport!.seal(content));

  /// Bytes in the place of a frame.
  void sendGarbage(Uint8List frame) => _socket.add(frameOf(frame));

  Future<void> close() {
    _isClosing = true;
    return _socket.close();
  }

  void _finish() {
    if (_done.isCompleted) return;
    _done.complete();
    _onEnd(this);
  }

  void _receive(Uint8List data) {
    var bytes = data;
    if (_start case final start?) {
      start.add(data);
      final rest = _withoutStart(start.toBytes());
      if (rest == null) return;
      _start = null;
      bytes = rest;
    }
    for (final frame in _frames.add(bytes)) {
      final transport = _transport;
      if (transport != null) {
        final stanza = decodeNode(transport.open(frame));
        heard.add(stanza);
        if (stanza['id'] == _lastWords) _lastRead.complete();
        if (!isSilent) _onStanza(this, stanza);
      } else if (!_hasAnswered) {
        _hasAnswered = true;
        _socket.add(_handshake.answer(frame));
      } else {
        final (key, payload, transport) = _handshake.accept(frame);
        noiseKey = key;
        this.payload = ClientPayload.read(ProtoReader(payload));
        _transport = transport;
        _onPayload(this);
      }
    }
  }

  /// What comes behind the bytes that begin a connection, or null when they are not
  /// complete.
  Uint8List? _withoutStart(Uint8List bytes) {
    var at = 0;
    if (bytes.length >= 7 && bytes[0] == 0x45 && bytes[1] == 0x44) {
      final length = bytes[4] << 16 | bytes[5] << 8 | bytes[6];
      if (bytes.length < 7 + length) return null;
      routingInfo = bytes.sublist(7, 7 + length);
      at = 7 + length;
    }
    if (bytes.length < at + noisePrologue.length) return null;
    final prologue = bytes.sublist(at, at + noisePrologue.length);
    if (!constantTimeEquals(prologue, noisePrologue)) {
      throw const FormatException('Not the beginning of WhatsApp');
    }
    return bytes.sublist(at + noisePrologue.length);
  }
}
