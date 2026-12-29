import 'package:meta/meta.dart';

/// Where mail is fetched from or handed in, and how the connection is encrypted.
@immutable
final class MailServer {
  const MailServer(this.host, this.port, {required this.startsPlain});

  /// Encrypted from the first byte, unless [port] is one where servers begin
  /// in the open and switch to TLS before anything else is said.
  MailServer.at(this.host, this.port) : startsPlain = beginsPlain(port);

  final String host;
  final int port;

  /// The connection is switched to TLS with STARTTLS. A server that will not is
  /// left at once.
  final bool startsPlain;

  static bool beginsPlain(int port) =>
      const {25, 143, 587, 2525}.contains(port);

  @override
  bool operator ==(Object other) =>
      other is MailServer &&
      other.host == host &&
      other.port == port &&
      other.startsPlain == startsPlain;

  @override
  int get hashCode => Object.hash(host, port, startsPlain);

  @override
  String toString() => '$host:$port';
}
