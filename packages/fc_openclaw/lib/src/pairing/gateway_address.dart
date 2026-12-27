import 'dart:io';

import 'package:meta/meta.dart';

/// Where a gateway listens, in the one spelling all parts of the client use.
@immutable
final class GatewayAddress {
  const GatewayAddress._(this.uri);

  /// Reads what a person types or a setup code carries: `wss://host:port/path`,
  /// `https://host`, `host:port` or a bare host. Without a scheme, a host that
  /// may be reached in clear text gets `ws`, any other `wss`.
  ///
  /// Throws [FormatException] for other schemes and for addresses that embed
  /// credentials.
  factory GatewayAddress.parse(String input) =>
      tryParse(input) ?? (throw const FormatException('Not a gateway address'));

  static GatewayAddress? tryParse(String input) {
    final text = input.trim();
    if (text.isEmpty) return null;
    if (text.contains('://')) return _fromUri(Uri.tryParse(text));
    final withScheme = Uri.tryParse('wss://$text');
    if (withScheme == null || withScheme.host.isEmpty) return null;
    return _fromUri(
      allowsCleartext(withScheme.host)
          ? withScheme.replace(scheme: 'ws')
          : withScheme,
      // "host" alone means the standard port of a gateway on a local network.
      defaultPort: withScheme.hasPort || !allowsCleartext(withScheme.host)
          ? null
          : defaultGatewayPort,
    );
  }

  /// Port of a gateway that was not configured otherwise.
  static const defaultGatewayPort = 18789;

  /// Always `ws` or `wss`, without user info, query, fragment, default port or
  /// trailing slash.
  final Uri uri;

  bool get isEncrypted => uri.scheme == 'wss';

  /// Whether the traffic is encrypted or stays on the phone or its local
  /// network. Tokens must not be sent to any other address.
  bool get isSafe => isEncrypted || allowsCleartext(uri.host);

  /// Whether the gateway runs on this phone, so that no network is needed.
  bool get isLoopback => _isLoopback(_policyHost(uri.host));

  /// Whether `ws://` may be used for [host]: this device, private and
  /// link-local addresses, those of Tailscale, which encrypts on its own, and
  /// names that only have a meaning in such a network: `nas`, `studio.local`,
  /// `laptop.tail1a2b.ts.net`.
  ///
  /// What a name leads to is known after it was looked up. A connector has to
  /// refuse the connection if [allowsCleartext] is false for that address.
  static bool allowsCleartext(String host) {
    var name = _policyHost(host);
    if (name.isEmpty) return false;
    if (_isLoopback(name)) return true;
    final zone = name.indexOf('%');
    if (zone >= 0) name = name.substring(0, zone);
    final address = InternetAddress.tryParse(name);
    if (address == null) return _isLocalName(name);
    var bytes = address.rawAddress;
    if (_isMappedIpv4(bytes)) bytes = bytes.sublist(12);
    if (bytes.length == 4) {
      return bytes[0] == 10 ||
          (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
          (bytes[0] == 192 && bytes[1] == 168) ||
          (bytes[0] == 169 && bytes[1] == 254) ||
          // Shared address space, which Tailscale uses.
          (bytes[0] == 100 && bytes[1] >= 64 && bytes[1] < 128);
    }
    final isLinkLocal = bytes[0] == 0xfe && bytes[1] & 0xc0 == 0x80;
    final isUniqueLocal = bytes[0] & 0xfe == 0xfc;
    return isLinkLocal || isUniqueLocal;
  }

  static bool _isLocalName(String name) =>
      name.length <= 253 &&
      _hostName.hasMatch(name) &&
      // Some systems read a number as an address nobody would recognize.
      !_number.hasMatch(name) &&
      (!name.contains('.') || _localSuffix.hasMatch(name));

  static final _hostName = RegExp(
    r'^[a-z0-9](?:[a-z0-9_-]{0,61}[a-z0-9])?'
    r'(?:\.[a-z0-9](?:[a-z0-9_-]{0,61}[a-z0-9])?)*$',
  );
  static final _number = RegExp(r'^(?:0x[0-9a-f]*|[0-9]+)$');
  static final _localSuffix = RegExp(r'\.(?:local|lan|home\.arpa|ts\.net)$');

  static GatewayAddress? _fromUri(Uri? uri, {int? defaultPort}) {
    if (uri == null || uri.host.isEmpty || uri.userInfo.isNotEmpty) return null;
    final scheme = switch (uri.scheme) {
      'ws' || 'http' => 'ws',
      'wss' || 'https' => 'wss',
      _ => null,
    };
    if (scheme == null) return null;
    final port = uri.hasPort ? uri.port : defaultPort;
    final standard = scheme == 'ws' ? 80 : 443;
    if (port != null && (port < 1 || port > 65535)) return null;
    return GatewayAddress._(
      Uri(
        scheme: scheme,
        host: uri.host,
        port: port == standard ? null : port,
        path: uri.path.replaceFirst(RegExp(r'/+$'), ''),
      ),
    );
  }

  static String _policyHost(String host) => host
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'^\[|\]$'), '')
      .replaceFirst(RegExp(r'\.$'), '');

  static bool _isLoopback(String host) {
    // The Android emulator reaches the computer it runs on by this address.
    if (host == 'localhost' || host == '10.0.2.2') return true;
    final address = host.contains('%') ? null : InternetAddress.tryParse(host);
    if (address == null) return false;
    final bytes = address.rawAddress;
    return address.isLoopback || (_isMappedIpv4(bytes) && bytes[12] == 127);
  }

  static bool _isMappedIpv4(List<int> bytes) =>
      bytes.length == 16 &&
      bytes.take(10).every((b) => b == 0) &&
      bytes[10] == 0xff &&
      bytes[11] == 0xff;

  @override
  bool operator ==(Object other) => other is GatewayAddress && other.uri == uri;

  @override
  int get hashCode => uri.hashCode;

  @override
  String toString() => uri.toString();
}
