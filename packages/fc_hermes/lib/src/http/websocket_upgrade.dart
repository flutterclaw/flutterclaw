import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';

import '../connection/failure.dart';
import 'network_failure.dart';
import 'request_abort.dart';

/// What a server answered instead of opening a WebSocket.
final class UpgradeRefused implements Exception {
  const UpgradeRefused(
    this.status,
    this.body, {
    this.location,
    this.contentType,
  });

  final int status;

  /// The first part of the body, where some servers say why.
  final String body;
  final String? location;
  final String? contentType;

  @override
  String toString() => 'The server answered $status to the socket request';
}

/// Opens a WebSocket without the habits of `WebSocket.connect`, which follows
/// redirects, and thus shows a ticket to another server, and hides why it was
/// refused.
///
/// Throws [UpgradeRefused] for any answer but a WebSocket, and a
/// [HermesFailure] without an answer.
Future<MessageSocket> upgradeToWebSocket(
  HttpClient client,
  Uri url, {
  List<String> protocols = const [],
  Map<String, String> headers = const {},
  Duration timeout = const Duration(seconds: 15),
}) async {
  final abort = RequestAbort();
  try {
    return await _upgrade(
      client,
      url,
      protocols,
      headers,
      abort,
    ).timeout(timeout);
  } on UpgradeRefused {
    rethrow;
  } on Object catch (error, stack) {
    abort.fire();
    throwNetworkFailure(error, stack);
  }
}

Future<MessageSocket> _upgrade(
  HttpClient client,
  Uri url,
  List<String> protocols,
  Map<String, String> headers,
  RequestAbort abort,
) async {
  final key = base64Encode(randomBytes(16));
  final request = await client.openUrl(
    'GET',
    url.replace(scheme: url.scheme == 'wss' ? 'https' : 'http'),
  );
  abort.attach(request);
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
    throw UpgradeRefused(
      response.statusCode,
      await _beginningOf(response),
      location: response.headers.value(HttpHeaders.locationHeader),
      contentType: response.headers.value(HttpHeaders.contentTypeHeader),
    );
  }
  final socket = await response.detachSocket();
  // Too late for the caller, who has given up.
  if (abort.isFired) {
    socket.destroy();
    throw const HttpException('The socket opened too late');
  }
  if (response.headers.value('Sec-WebSocket-Accept') != _acceptFor(key)) {
    socket.destroy();
    throw const HermesFailure(
      HermesFailureKind.protocolError,
      detail: 'The WebSocket handshake was not answered correctly',
    );
  }
  final protocol = response.headers.value('Sec-WebSocket-Protocol');
  return IoMessageSocket(
    WebSocket.fromUpgradedSocket(
      socket,
      protocol: protocol,
      serverSide: false,
      compression: CompressionOptions.compressionOff,
    ),
  );
}

String _acceptFor(String key) => base64Encode(
  sha1
      .convert(ascii.encode('${key}258EAFA5-E914-47DA-95CA-C5AB0DC85B11'))
      .bytes,
);

Future<String> _beginningOf(HttpClientResponse response) async {
  final text = StringBuffer();
  await for (final part in response.transform(
    const Utf8Decoder(allowMalformed: true),
  )) {
    text.write(part);
    if (text.length > 2048) break;
  }
  return text.toString();
}
