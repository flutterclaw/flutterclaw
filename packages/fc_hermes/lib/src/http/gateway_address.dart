/// The address of a Hermes server, cleaned up from what a user typed or
/// pasted.
final class GatewayAddress {
  const GatewayAddress._(this.base, this.token, this.schemeWasGuessed);

  /// Accepts `host`, `host:port`, an `http(s)` address with or without a path,
  /// and the `ws(s)://…/api/ws?token=…` address that servers print.
  ///
  /// Without a scheme a public name means https, while an address in the local
  /// network means http, because nobody has a certificate there.
  ///
  /// Throws a [FormatException] if [input] is not an address.
  factory GatewayAddress.parse(String input) {
    final text = input.trim();
    if (text.isEmpty) throw const FormatException('No address');
    final hasScheme = RegExp('^[a-zA-Z][a-zA-Z0-9+.-]*://').hasMatch(text);
    var uri = Uri.parse(hasScheme ? text : 'http://$text');
    if (uri.host.isEmpty) throw FormatException('Not an address', input);
    final scheme = switch (uri.scheme.toLowerCase()) {
      _ when !hasScheme => isLocalHost(uri.host) ? 'http' : 'https',
      'http' || 'ws' => 'http',
      'https' || 'wss' => 'https',
      _ => throw FormatException('Not a web address', input),
    };
    final token = uri.queryParameters['token'];
    var path = uri.path;
    if (path.endsWith('/api/ws')) {
      path = path.substring(0, path.length - '/api/ws'.length);
    }
    while (path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    uri = Uri(
      scheme: scheme,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      path: path,
    );
    return GatewayAddress._(
      uri,
      token == null || token.isEmpty ? null : token,
      !hasScheme,
    );
  }

  /// Scheme, host, port and an optional path prefix without a final slash.
  final Uri base;

  /// The access key, if the address contained one. Store it as a secret and
  /// forget the address the user pasted.
  final String? token;

  /// The user did not say http or https, so trying the other one is fair.
  final bool schemeWasGuessed;

  bool get isEncrypted => base.scheme == 'https';

  /// Whether the server is this machine, as seen from here.
  bool get isLoopback => _isLoopback(base.host);

  /// Without encryption anybody on the way can read the chats. Fine at home,
  /// worth a warning elsewhere.
  bool get isExposed => !isEncrypted && !isLocalHost(base.host);

  /// The same server with the other scheme.
  GatewayAddress withScheme(String scheme) => GatewayAddress._(
    base.replace(scheme: scheme, port: base.hasPort ? base.port : null),
    token,
    false,
  );

  /// The address of [path] on this server.
  Uri resolve(String path, [Map<String, String> query = const {}]) =>
      base.replace(
        path: '${base.path}$path',
        queryParameters: query.isEmpty ? null : query,
      );

  Uri socket([Map<String, String> query = const {}]) =>
      resolve('/api/ws', query).replace(scheme: isEncrypted ? 'wss' : 'ws');

  /// Names and addresses that only make sense within a local network, or
  /// within a private one such as Tailscale's.
  static bool isLocalHost(String host) {
    final name = host.toLowerCase();
    if (_isLoopback(name)) return true;
    if (_octetsOf(name) case [final a, final b, ...]) {
      return a == 10 ||
          (a == 172 && b >= 16 && b < 32) ||
          (a == 192 && b == 168) ||
          (a == 169 && b == 254) ||
          (a == 100 && b >= 64 && b < 128);
    }
    if (name.contains(':')) {
      return name.startsWith('fe80') ||
          name.startsWith('fc') ||
          name.startsWith('fd');
    }
    return !name.contains('.') ||
        name.endsWith('.local') ||
        name.endsWith('.lan') ||
        name.endsWith('.home.arpa');
  }

  static bool _isLoopback(String host) =>
      host == 'localhost' || host == '::1' || (_octetsOf(host)?.first == 127);

  /// The four numbers of an IPv4 address, or null for a name such as
  /// `127.example.com`.
  static List<int>? _octetsOf(String host) {
    final parts = host.split('.');
    final octets = [for (final part in parts) ?int.tryParse(part)];
    return parts.length == 4 && octets.length == 4 ? octets : null;
  }

  @override
  String toString() => base.toString();

  @override
  bool operator ==(Object other) =>
      other is GatewayAddress && other.base == base;

  @override
  int get hashCode => base.hashCode;
}
