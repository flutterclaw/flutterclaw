import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:fc_core/fc_core.dart';

/// Opens a socket to [url]. With [tlsFingerprint], a lower-case hex SHA-256,
/// only the certificate with that fingerprint may be accepted.
///
/// Throws a [TlsException] for a certificate that is not trusted, and that or
/// any other exception if the gateway cannot be reached.
typedef SocketConnector = Future<MessageSocket> Function(
  Uri url, {
  required Duration timeout,
  String? tlsFingerprint,
});

/// [SocketConnector] over the network.
Future<MessageSocket> connectToGateway(
  Uri url, {
  required Duration timeout,
  String? tlsFingerprint,
}) async {
  if (tlsFingerprint == null || url.scheme != 'wss') {
    return IoMessageSocket.connect(url, timeout: timeout);
  }
  // Without trusted roots every certificate reaches the callback, so the
  // fingerprint decides alone, also for a certificate that a public authority
  // signed for somebody else.
  final client = HttpClient(context: SecurityContext(withTrustedRoots: false))
    ..badCertificateCallback = (certificate, host, port) => constantTimeEquals(
      sha256.convert(certificate.der).toString(),
      tlsFingerprint,
    );
  try {
    return await IoMessageSocket.connect(url, timeout: timeout, client: client);
  } finally {
    // The upgraded socket has left the client and stays open.
    client.close();
  }
}
