import 'dart:async';
import 'dart:io';

import 'package:fc_core/fc_core.dart';

import '../connection/failure.dart';
import 'network_failure.dart';

/// Opens a WebSocket at [url].
///
/// Throws [SocketRefused] for any answer but a WebSocket, and a [HermesFailure]
/// without an answer.
Future<MessageSocket> upgradeToWebSocket(
  HttpClient client,
  Uri url, {
  List<String> protocols = const [],
  Map<String, String> headers = const {},
  Duration timeout = const Duration(seconds: 15),
}) async {
  try {
    return await IoMessageSocket.connect(
      url,
      client: client,
      protocols: protocols,
      headers: headers,
      timeout: timeout,
    );
  } on SocketRefused {
    rethrow;
  } on WebSocketException {
    throw const HermesFailure(
      HermesFailureKind.protocolError,
      detail: 'The WebSocket handshake was not answered correctly',
    );
  } on Object catch (error, stack) {
    throwNetworkFailure(error, stack);
  }
}
