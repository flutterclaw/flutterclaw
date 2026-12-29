import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../api/closed.dart';
import '../crypto/primitives.dart';
import '../noise/frame_reader.dart';
import '../noise/handshake.dart';
import '../noise/noise_state.dart';
import '../wire/node.dart';
import '../wire/node_reader.dart';
import '../wire/node_writer.dart';
import 'close_reason.dart';
import 'wa_server.dart';

final Logger _log = Logger('fc.whatsapp.socket');

/// One encrypted connection to the server, which carries stanzas both ways.
final class WaSocket {
  WaSocket._(this._socket, this._line, this._handshake, this._onStanza);

  /// For everything until the server has proved who it is.
  static const patience = Duration(seconds: 20);

  /// Connects, and proves to the server who this device is once the server has
  /// proved that it is WhatsApp. Throws a [WaClosed] or a [CancelledException],
  /// and then nothing of it is left.
  static Future<WaSocket> open(
    WaServer server, {
    required CurveKeyPair noiseKey,
    required Uint8List payload,
    required void Function(WaNode stanza) onStanza,
    required CancelToken cancel,
    Uint8List? routingInfo,
  }) async {
    final line = _Line();
    try {
      return await cancel.race(
        _open(
          server,
          line,
          noiseKey,
          payload,
          routingInfo,
          onStanza,
        ).timeout(patience),
      );
    } on Object catch (error) {
      line.cut();
      cancel.throwIfCancelled();
      _log.info('No connection: ${error.runtimeType}');
      throw closedByError(error);
    } finally {
      line.client.close();
    }
  }

  static Future<WaSocket> _open(
    WaServer server,
    _Line line,
    CurveKeyPair noiseKey,
    Uint8List payload,
    Uint8List? routingInfo,
    void Function(WaNode stanza) onStanza,
  ) async {
    final hasRoute = routingInfo != null && routingInfo.isNotEmpty;
    final meter = MessageMeter(_longestMessage);
    // [close] closes it.
    // ignore: close_sinks
    final socket = await openWebSocket(
      hasRoute
          ? server.chat.replace(
              queryParameters: {'ED': base64UrlNoPad(routingInfo)},
            )
          : server.chat,
      client: line.client,
      headers: const {'Origin': 'https://web.whatsapp.com'},
      timeout: patience,
      meter: meter,
    );
    final handshake = ClientHandshake(rootKey: server.rootKey);
    final self = WaSocket._(
      socket,
      line,
      (frame) => handshake.finish(frame, noiseKey: noiseKey, payload: payload),
      onStanza,
    );
    socket.listen(
      (data) {
        meter.delivered();
        self._receive(data);
      },
      onError: (Object _) => self._finish(const WaClosed(WaEnd.lost)),
      onDone: () => self._finish(const WaClosed(WaEnd.lost)),
      cancelOnError: true,
    );
    socket.add(handshake.hello(routingInfo: routingInfo));
    await self._opened.future;
    return self;
  }

  /// A frame has at most 16 MB, and the end of one before it can come with it.
  static const _longestMessage = 2 * (maxFrameBytes + 1);

  final WebSocket _socket;
  final _Line _line;
  final (Uint8List, NoiseTransport) Function(Uint8List frame) _handshake;
  final void Function(WaNode stanza) _onStanza;
  final FrameReader _frames = FrameReader(
    maxBytes: ClientHandshake.maxAnswerBytes,
  );
  final Completer<void> _opened = Completer()..future.ignore();
  final Completer<WaClosed> _done = Completer();
  NoiseTransport? _transport;

  /// Completes when the connection has ended, whoever ended it.
  Future<WaClosed> get done => _done.future;

  /// Sends [stanza] behind everything that was sent before. Throws a [WaClosed]
  /// when there is no connection any more.
  ///
  /// The number of a frame is a part of its encryption, and the server counts as
  /// well. So nothing may wait between the two steps in here; the socket itself
  /// is the queue.
  void send(WaNode stanza) {
    final transport = _transport;
    if (_done.isCompleted || transport == null) {
      throw const WaClosed(WaEnd.lost);
    }
    _socket.add(transport.seal(encodeNode(stanza)));
  }

  /// Sends what is still waiting, says goodbye and ends the connection, for which
  /// a server that is gone has two seconds.
  Future<void> close() async {
    _finish(const WaClosed(WaEnd.lost));
    try {
      await _socket.close(WebSocketStatus.normalClosure).timeout(_farewell);
    } on Exception catch (error) {
      _log.fine('The server did not say goodbye: ${error.runtimeType}');
    } finally {
      _line.cut();
    }
  }

  /// Ends the connection without waiting for anybody.
  Future<void> drop() {
    _finish(const WaClosed(WaEnd.lost));
    _line.cut();
    return Future.value();
  }

  static const _farewell = Duration(seconds: 2);

  void _receive(Object? data) {
    if (_done.isCompleted) return;
    if (data is! List<int>) return _finish(const WaClosed(WaEnd.lost));
    try {
      final bytes = data is Uint8List ? data : Uint8List.fromList(data);
      for (final frame in _frames.add(bytes)) {
        if (_done.isCompleted) return;
        final transport = _transport;
        transport == null ? _shakeHands(frame) : _read(transport, frame);
      }
    } on WaClosed catch (closed) {
      _finish(closed);
    } on Object catch (error) {
      // What follows in the stream cannot be read either.
      if (error is! FormatException && error is! CryptoFailure) rethrow;
      _log.warning('The stream is broken', error);
      _finish(const WaClosed(WaEnd.lost));
    }
  }

  void _shakeHands(Uint8List frame) {
    final (finish, transport) = _handshake(frame);
    _socket.add(finish);
    _frames.maxBytes = maxFrameBytes;
    _transport = transport;
    _opened.complete();
  }

  void _read(NoiseTransport transport, Uint8List frame) {
    final content = transport.open(frame);
    final WaNode stanza;
    try {
      stanza = decodeNode(content);
    } on FormatException catch (error) {
      // Only this one is of no use. Ending the connection for it would bring it
      // again and again.
      return _log.warning('A stanza cannot be read', error.message);
    }
    _onStanza(stanza);
  }

  void _finish(WaClosed closed) {
    if (_done.isCompleted) return;
    if (!_opened.isCompleted) _opened.completeError(closed);
    _done.complete(closed);
  }
}

/// The connection below the WebSocket, which can be cut at any moment. A
/// WebSocket alone only offers to wait for the other side.
final class _Line {
  _Line() {
    client
      // WhatsApp must not learn which program this is.
      ..userAgent = null
      ..connectionFactory = _connect;
  }

  final HttpClient client = HttpClient();
  bool _isCut = false;
  Socket? _socket;

  Future<ConnectionTask<Socket>> _connect(
    Uri url,
    String? proxyHost,
    int? proxyPort,
  ) async {
    final ConnectionTask<Socket> task;
    if (proxyHost != null) {
      task = await Socket.startConnect(proxyHost, proxyPort!);
    } else if (url.isScheme('https')) {
      task = await SecureSocket.startConnect(url.host, url.port);
    } else {
      task = await Socket.startConnect(url.host, url.port);
    }
    task.socket.then((socket) {
      _socket = socket;
      if (_isCut) socket.destroy();
    }).ignore();
    return task;
  }

  void cut() {
    _isCut = true;
    client.close(force: true);
    _socket?.destroy();
  }
}
