import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha1;

import '../ids.dart';
import 'keep_alive.dart';
import 'message_meter.dart';

/// What a server answered instead of opening a WebSocket.
final class SocketRefused extends WebSocketException {
  const SocketRefused(this.status, this.body, {this.location, this.contentType})
    : super('The server answered $status to the socket request', status);

  final int status;

  /// The first part of the body, where some servers say why.
  final String body;

  /// Where a redirect would lead. It is never followed.
  final String? location;
  final String? contentType;
}

/// Opens a WebSocket without the habits of `WebSocket.connect`, which follows
/// redirects, and thus shows a key to another server or sends it unencrypted,
/// and hides why it was refused.
///
/// [keepAlive] ends the connection when the other side has vanished. Leave it
/// out when the protocol has a heartbeat of its own.
///
/// A message past the limit of [meter] ends the connection.
///
/// Throws [SocketRefused] for any answer but a WebSocket, [TimeoutException], and
/// what `dart:io` throws without an answer.
Future<WebSocket> openWebSocket(
  Uri url, {
  HttpClient? client,
  Iterable<String> protocols = const [],
  Map<String, String> headers = const {},
  Duration timeout = const Duration(seconds: 15),
  KeepAlive? keepAlive,
  MessageMeter? meter,
}) async {
  final own = client == null ? HttpClient() : null;
  final attempt = _Attempt();
  try {
    return await attempt
        .open(client ?? own!, url, protocols, headers, keepAlive, meter)
        .timeout(timeout);
  } on Object {
    attempt.giveUp();
    rethrow;
  } finally {
    // The socket has left it by now.
    own?.close();
  }
}

/// One attempt, which can be given up at any moment, also while the connection
/// is still being made.
final class _Attempt {
  HttpClientRequest? _request;
  bool _isGivenUp = false;

  void giveUp() {
    _isGivenUp = true;
    _request?.abort();
  }

  Future<WebSocket> open(
    HttpClient client,
    Uri url,
    Iterable<String> protocols,
    Map<String, String> headers,
    KeepAlive? keepAlive,
    MessageMeter? meter,
  ) async {
    final key = base64Encode(randomBytes(16));
    final request = await client.openUrl(
      'GET',
      url.replace(
        scheme: switch (url.scheme) {
          'wss' || 'https' => 'https',
          _ => 'http',
        },
      ),
    );
    // Its error is reported by whatever waits for the answer.
    request.done.ignore();
    _request = request;
    if (_isGivenUp) {
      request.abort();
      throw const HttpException('The socket was given up');
    }
    request
      ..followRedirects = false
      // Some servers close the connection after a refusal without saying so.
      // Then the next request must not find it in the pool.
      ..persistentConnection = false
      ..headers.set(HttpHeaders.connectionHeader, 'Upgrade')
      ..headers.set(HttpHeaders.upgradeHeader, 'websocket')
      ..headers.set('Sec-WebSocket-Key', key)
      ..headers.set('Sec-WebSocket-Version', '13');
    if (protocols.isNotEmpty) {
      request.headers.set('Sec-WebSocket-Protocol', protocols.join(', '));
    }
    headers.forEach(request.headers.set);
    final response = await request.close();
    if (response.statusCode != HttpStatus.switchingProtocols) {
      throw SocketRefused(
        response.statusCode,
        await _beginningOf(response),
        location: response.headers.value(HttpHeaders.locationHeader),
        contentType: response.headers.value(HttpHeaders.contentTypeHeader),
      );
    }
    final socket = await response.detachSocket();
    if (_isGivenUp) {
      socket.destroy();
      throw const HttpException('The socket opened too late');
    }
    if (response.headers.value('Sec-WebSocket-Accept') != _acceptFor(key)) {
      socket.destroy();
      throw const WebSocketException(
        'The handshake was not answered correctly',
      );
    }
    final isWatched = keepAlive == null || keepAlive.applyTo(socket);
    return WebSocket.fromUpgradedSocket(
      meter == null ? socket : MeteredSocket(socket, meter),
      protocol: response.headers.value('Sec-WebSocket-Protocol'),
      serverSide: false,
      // Both reference servers drop extensions; compression also costs CPU and
      // memory per connection, which a phone does not have to spare.
      compression: CompressionOptions.compressionOff,
    )..pingInterval = isWatched ? null : keepAlive.idle;
  }

  static String _acceptFor(String key) => base64Encode(
    sha1
        .convert(ascii.encode('${key}258EAFA5-E914-47DA-95CA-C5AB0DC85B11'))
        .bytes,
  );

  static Future<String> _beginningOf(HttpClientResponse response) async {
    final text = StringBuffer();
    await for (final part in response.transform(
      const Utf8Decoder(allowMalformed: true),
    )) {
      text.write(part);
      if (text.length > 2048) break;
    }
    return text.toString();
  }
}
