import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';

import 'request.dart';

/// Server side of a WebSocket, with the limits a phone needs.
///
/// Compared to a plain `dart:io` WebSocket it bounds what a client may send
/// before it has signed in, and it notices a client that stopped reading before
/// the frames waiting for it fill the memory.
final class GatewaySocket implements MessageSocket {
  GatewaySocket._(
    this._socket,
    this._wire, {
    required this.peer,
    required this.maxBufferedBytes,
  }) {
    _wire
      ..onQuotaExceeded = () {
        unawaited(close(1009, 'preauth payload too large'));
      }
      ..onMessageTooLong = () {
        unawaited(close(1009, 'message too big'));
      };
    _subscription = _socket.listen(
      (Object? frame) {
        _wire.message.delivered();
        if (_closing != null) return;
        switch (frame) {
          case final String text:
            _incoming.add(text);
          case final List<int> bytes:
            _incoming.add(utf8.decode(bytes, allowMalformed: true));
        }
      },
      onError: (Object _) {},
      onDone: _finish,
      cancelOnError: false,
    );
  }

  static const KeepAlive _keepAlive = KeepAlive();

  /// Completes the handshake of [request], which must be a valid upgrade; see
  /// [isUpgrade].
  static Future<GatewaySocket> accept(
    HttpRequest request, {
    required Peer peer,
    String? protocol,
    int maxMessageBytes = 16 << 20,
    int? quotaBytes,
    int maxBufferedBytes = 8 << 20,
  }) async {
    final key = request.headers.value('sec-websocket-key')!;
    // ignore: close_sinks, detachSocket ends it.
    final response = request.response
      ..statusCode = HttpStatus.switchingProtocols
      ..headers.set(HttpHeaders.connectionHeader, 'Upgrade')
      ..headers.set(HttpHeaders.upgradeHeader, 'websocket')
      ..headers.set('sec-websocket-accept', acceptKey(key));
    if (protocol != null) {
      response.headers.set('sec-websocket-protocol', protocol);
    }
    response.headers.contentLength = 0;
    // ignore: close_sinks, the WebSocket owns it from here on.
    final wire = _MeteredSocket(
      await response.detachSocket(),
      quotaBytes,
      MessageMeter(maxMessageBytes),
    );
    // Finds out about clients that vanished without a word. The system knows
    // that of a program on this phone.
    final isWatched = peer.isLoopback || _keepAlive.applyTo(wire.inner);
    return GatewaySocket._(
      WebSocket.fromUpgradedSocket(
        wire,
        protocol: protocol,
        serverSide: true,
        // Compression costs CPU and 300 KB per connection.
        compression: CompressionOptions.compressionOff,
        maxPayloadLength: maxMessageBytes,
      )..pingInterval = isWatched ? null : _keepAlive.idle,
      wire,
      peer: peer,
      maxBufferedBytes: maxBufferedBytes,
    );
  }

  static bool isUpgrade(HttpRequest request) {
    final headers = request.headers;
    bool holds(String name, String token) =>
        headers[name]?.any(
          (line) =>
              line.split(',').any((part) => part.trim().toLowerCase() == token),
        ) ??
        false;
    return request.method == 'GET' &&
        holds(HttpHeaders.connectionHeader, 'upgrade') &&
        holds(HttpHeaders.upgradeHeader, 'websocket');
  }

  /// Whether an upgrade carries what the handshake needs.
  static bool isWellFormed(HttpRequest request) =>
      request.headers.value('sec-websocket-version') == '13' &&
      (request.headers.value('sec-websocket-key') ?? '').isNotEmpty;

  /// RFC 6455, section 4.2.2.
  static String acceptKey(String key) => base64Encode(
    sha1
        .convert(
          ascii.encode(
            '$key'
            '258EAFA5-E914-47DA-95CA-C5AB0DC85B11',
          ),
        )
        .bytes,
  );

  final WebSocket _socket;
  final _MeteredSocket _wire;

  final Peer peer;

  /// A client that lets this much pile up is disconnected.
  final int maxBufferedBytes;
  final StreamController<String> _incoming = StreamController();
  final Completer<SocketClose> _done = Completer();
  late final StreamSubscription<Object?> _subscription;
  int _queued = 0;

  /// How this side closed the connection. `dart:io` goes on reporting the
  /// socket as open until the peer has answered.
  SocketClose? _closing;

  /// Bytes that were sent but have not left the process yet.
  int get bufferedBytes {
    final waiting = _queued - _wire.flushed;
    if (waiting > 0) return waiting;
    // Control frames are flushed without having been counted. Starting over
    // whenever nothing waits keeps them from adding up.
    _queued = _wire.flushed = 0;
    return 0;
  }

  /// The client signed in: it may now send as much as it likes.
  void liftQuota() {
    _wire.quota = null;
    peer.signedIn();
  }

  @override
  Stream<String> get messages => _incoming.stream;

  @override
  Future<SocketClose> get done => _done.future;

  @override
  bool get isOpen =>
      _closing == null &&
      !_done.isCompleted &&
      _socket.readyState == WebSocket.open;

  @override
  String? get protocol => _socket.protocol;

  @override
  void send(String message) => sendBytes(utf8.encode(message));

  /// Sends text that is already encoded as UTF-8. A frame that goes to several
  /// clients is encoded once.
  void sendBytes(Uint8List utf8Text) {
    if (!isOpen) return;
    final length = utf8Text.length;
    _queued += length + (length < 126 ? 2 : (length < 65536 ? 4 : 10));
    _socket.addUtf8Text(utf8Text);
    if (bufferedBytes > maxBufferedBytes) {
      unawaited(close(1008, 'slow consumer'));
    }
  }

  /// Ends [messages] at once, and completes when the client has heard it or did
  /// not listen for two seconds.
  @override
  Future<void> close([int code = 1000, String reason = '']) async {
    if (_done.isCompleted) return;
    if (_closing == null) {
      _closing = SocketClose(code, reason);
      unawaited(_incoming.close());
      // dart:io refuses to send "service restart" and "try again later", which
      // tell a client to come back. The wire puts them in.
      final isRefused = code >= 1012 && code <= 1014;
      if (isRefused) _wire.closeCode = code;
      unawaited(
        _socket.close(
          isRefused ? WebSocketStatus.goingAway : code,
          _fit(reason),
        ),
      );
    }
    // A peer that vanished never answers the close frame. dart:io gives up
    // after five seconds; do not make callers wait for that.
    await _done.future.timeout(
      const Duration(seconds: 2),
      onTimeout: () {
        _wire.destroy();
        _finish();
        return _done.future;
      },
    );
  }

  void _finish() {
    if (_done.isCompleted) return;
    final code = _socket.closeCode;
    _done.complete(
      _closing ??
          (code == null || code == WebSocketStatus.noStatusReceived
              ? const SocketClose(WebSocketStatus.abnormalClosure)
              : SocketClose(code, _socket.closeReason ?? '')),
    );
    unawaited(_subscription.cancel());
    unawaited(_incoming.close());
  }

  /// A close reason may use at most 123 bytes of UTF-8.
  static String _fit(String reason) {
    if (utf8.encode(reason).length <= 123) return reason;
    var end = reason.length < 120 ? reason.length : 120;
    while (utf8.encode(reason.substring(0, end)).length > 120) {
      end--;
    }
    return reason.substring(0, end);
  }
}

/// Counts the bytes of a socket in both directions.
final class _MeteredSocket extends SocketWrapper {
  _MeteredSocket(super.inner, this.quota, this.message);

  final MessageMeter message;
  void Function()? onMessageTooLong;

  /// Bytes the peer may still send; null for no limit.
  int? quota;
  void Function()? onQuotaExceeded;
  bool _exceeded = false;

  /// Bytes handed to the operating system so far.
  int flushed = 0;

  /// Replaces the code in the close frame this side sends.
  int? closeCode;
  bool _isCloseHeader = false;

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => inner
      .where((chunk) {
        if (_exceeded) return false;
        if (!message.take(chunk.length)) {
          _exceeded = true;
          onMessageTooLong?.call();
          return false;
        }
        final left = quota;
        if (left == null) return true;
        if (chunk.length <= left) {
          quota = left - chunk.length;
          return true;
        }
        // What follows is dropped unread, so that it costs no memory.
        _exceeded = true;
        onQuotaExceeded?.call();
        return false;
      })
      .listen(
        onData,
        onError: onError,
        onDone: onDone,
        cancelOnError: cancelOnError,
      );

  @override
  Future<Object?> addStream(Stream<List<int>> stream) => inner.addStream(
    stream.map((chunk) {
      flushed += chunk.length;
      return closeCode == null ? chunk : _withCloseCode(chunk);
    }),
  );

  /// The header of a frame and its content come one after the other. No text
  /// starts with the byte of a close frame, so none is taken for one.
  List<int> _withCloseCode(List<int> chunk) {
    if (_isCloseHeader && chunk.length >= 2) {
      _isCloseHeader = false;
      return [closeCode! >> 8, closeCode! & 0xff, ...chunk.skip(2)];
    }
    _isCloseHeader = chunk.length == 2 && chunk.first == 0x88;
    return chunk;
  }

  @override
  void add(List<int> data) {
    flushed += data.length;
    inner.add(data);
  }
}
