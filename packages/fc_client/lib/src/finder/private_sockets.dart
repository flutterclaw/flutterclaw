import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart' show connectToGateway;

import 'network_area.dart';

/// Thrown instead of sending something without encryption over the internet.
final class PublicAddressRefused extends SocketException {
  const PublicAddressRefused() : super(text);

  static const String text = 'Unencrypted connection to a public address';
}

/// A client for a server at [url]. Without encryption it only connects within
/// private networks.
///
/// Whether a name such as `nas` leads there can change with every network the
/// phone joins, so the open connection is looked at, before the first byte is
/// sent. A proxy would hide where it leads, so none is used for it.
HttpClient clientFor(
  Uri url, {
  bool Function(InternetAddress address) isPrivate = isPrivateAddress,
}) {
  final client = HttpClient();
  if (const {'https', 'wss'}.contains(url.scheme)) return client;
  return client
    ..findProxy = null
    ..connectionFactory = (url, _, _) async {
      if (url.isScheme('https')) {
        // The answer to a plain request never leads to another scheme.
        throw UnsupportedError('This client is for http only');
      }
      final task = await Socket.startConnect(url.host, url.port);
      final checked = task.socket.then((socket) {
        if (isPrivate(socket.remoteAddress)) return socket;
        socket.destroy();
        throw const PublicAddressRefused();
      });
      return ConnectionTask.fromSocket(checked, task.cancel);
    };
}

/// [connectToGateway] with the client of [clientFor] where there is no
/// encryption.
Future<MessageSocket> connectSafely(
  Uri url, {
  required Duration timeout,
  String? tlsFingerprint,
}) async {
  if (url.scheme == 'wss') {
    return connectToGateway(
      url,
      timeout: timeout,
      tlsFingerprint: tlsFingerprint,
    );
  }
  final client = clientFor(url);
  try {
    return await IoMessageSocket.connect(url, timeout: timeout, client: client);
  } finally {
    // The upgraded socket has left the client and stays open.
    client.close();
  }
}
