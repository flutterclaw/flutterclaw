import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart' show connectToGateway;
import 'package:meta/meta.dart';

/// What an address answered to a request without any credentials.
@immutable
final class Answer {
  const Answer(
    this.status, {
    this.headers = const {},
    this.text = '',
    this.remote,
  });

  final int status;
  final Map<String, String> headers;
  final String text;

  /// Who really answered, after the name was looked up.
  final InternetAddress? remote;

  JsonMap? get json => tryDecodeJsonObject(text);
}

/// Asks unknown servers. It sends no credentials and no name of this phone,
/// follows no redirect, and reads only as much as a real answer can have.
final class Dialer {
  const Dialer({
    required this.userAgent,
    required this.connectLimit,
    required this.answerLimit,
  });

  static const int _maxBody = 256 * 1024;

  final String userAgent;

  /// Until there is a connection, with encryption if it has any.
  final Duration connectLimit;

  /// From there to the end of the answer.
  final Duration answerLimit;

  /// Throws what `dart:io` throws, and [TimeoutException].
  Future<Answer> get(Uri url) => _with((client) async {
    final request = await client.getUrl(url);
    _prepare(request);
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final response = await request.close();
    final remote = response.connectionInfo?.remoteAddress;
    final body = BytesBuilder(copy: false);
    await for (final part in response) {
      body.add(part);
      if (body.length > _maxBody) {
        // Whatever this is, it is not what was asked for.
        return Answer(response.statusCode, remote: remote);
      }
    }
    final headers = <String, String>{};
    response.headers.forEach((name, values) => headers[name] = values.first);
    return Answer(
      response.statusCode,
      headers: headers,
      text: utf8.decode(body.takeBytes(), allowMalformed: true),
      remote: remote,
    );
  });

  /// Opens a WebSocket at [url], which has an `http` scheme here, and returns
  /// the first message. Null if there is no WebSocket or it says nothing.
  Future<({String text, InternetAddress? remote})?> firstMessage(Uri url) =>
      _with((client) async {
        final request = await client.getUrl(url);
        _prepare(request);
        request.headers
          ..set(HttpHeaders.connectionHeader, 'Upgrade')
          ..set(HttpHeaders.upgradeHeader, 'websocket')
          ..set('Sec-WebSocket-Version', '13')
          ..set('Sec-WebSocket-Key', base64Encode(randomBytes(16)));
        final response = await request.close();
        final remote = response.connectionInfo?.remoteAddress;
        if (response.statusCode != HttpStatus.switchingProtocols) return null;
        final socket = WebSocket.fromUpgradedSocket(
          await response.detachSocket(),
          serverSide: false,
        );
        try {
          final first = await socket.first.timeout(answerLimit);
          return first is String ? (text: first, remote: remote) : null;
        } on StateError {
          return null;
        } finally {
          socket.close().ignore();
        }
      });

  /// The same for a server that is known by its certificate: only the one with
  /// [fingerprint], a lower-case hex SHA-256, is accepted.
  Future<String?> firstMessageOf(Uri url, String fingerprint) async {
    final socket = await connectToGateway(
      url.replace(scheme: 'wss'),
      timeout: connectLimit,
      tlsFingerprint: fingerprint,
    );
    try {
      return await socket.messages.first.timeout(answerLimit);
    } on StateError {
      return null;
    } finally {
      socket.close().ignore();
    }
  }

  void _prepare(HttpClientRequest request) => request
    ..followRedirects = false
    ..persistentConnection = false
    ..headers.set(HttpHeaders.userAgentHeader, userAgent);

  Future<T> _with<T>(Future<T> Function(HttpClient client) action) async {
    final client = HttpClient()..connectionTimeout = connectLimit;
    final result = action(client);
    try {
      return await result.timeout(connectLimit + answerLimit);
    } finally {
      // It can still fail when the client is closed, and nobody waits then.
      result.ignore();
      client.close(force: true);
    }
  }
}
