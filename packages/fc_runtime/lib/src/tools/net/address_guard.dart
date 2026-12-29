import 'dart:io';
import 'dart:typed_data';

/// Whether [address] is a public unicast address, reachable by anybody.
///
/// Everything else is off limits for requests a model or a web page can
/// trigger: this phone, the home network, the carrier's network, VPN peers and
/// the metadata services of cloud machines. IPv6 forms that carry an IPv4
/// address are judged by the address inside.
bool isPublicAddress(InternetAddress address) =>
    _isPublic(address.rawAddress, depth: 0);

bool _isPublic(Uint8List raw, {required int depth}) => switch (raw.length) {
  4 => _isPublicV4(raw),
  16 when depth == 0 => _isPublicV6(raw),
  _ => false,
};

bool _isPublicV4(Uint8List b) {
  final value = (b[0] << 24) | (b[1] << 16) | (b[2] << 8) | b[3];
  for (final (network, bits) in _blockedV4) {
    final shift = 32 - bits;
    if (value >> shift == network >> shift) return false;
  }
  return true;
}

/// IANA special-purpose blocks, plus the one public address that is a metadata
/// service (Azure).
const List<(int, int)> _blockedV4 = [
  (0x00000000, 8), // This network
  (0x0a000000, 8), // Private
  (0x64400000, 10), // Carrier NAT; also Tailscale and Alibaba metadata
  (0x7f000000, 8), // Loopback
  (0xa9fe0000, 16), // Link-local and metadata
  (0xac100000, 12), // Private
  (0xc0000000, 24), // Protocol assignments
  (0xc0000200, 24), // Documentation
  (0xc0586300, 24), // 6to4 relays
  (0xc0a80000, 16), // Private
  (0xc6120000, 15), // Benchmarks
  (0xc6336400, 24), // Documentation
  (0xcb007100, 24), // Documentation
  (0xa83f8110, 32), // Azure wire server
  (0xe0000000, 4), // Multicast
  (0xf0000000, 4), // Reserved and broadcast
];

bool _isPublicV6(Uint8List b) {
  Uint8List v4At(int offset) =>
      Uint8List.fromList(b.sublist(offset, offset + 4));
  bool startsWith(List<int> prefix) {
    for (var i = 0; i < prefix.length; i++) {
      if (b[i] != prefix[i]) return false;
    }
    return true;
  }

  const zeros10 = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
  // ::ffff:a.b.c.d, IPv4-mapped.
  if (startsWith([...zeros10, 0xff, 0xff])) {
    return _isPublic(v4At(12), depth: 1);
  }
  // 64:ff9b::/96, NAT64. Phones on IPv6-only networks reach every IPv4 server
  // through it, so public addresses must stay usable.
  if (startsWith(const [0, 0x64, 0xff, 0x9b, 0, 0, 0, 0, 0, 0, 0, 0])) {
    return _isPublic(v4At(12), depth: 1);
  }
  // 2002::/16, 6to4.
  if (startsWith(const [0x20, 0x02])) return _isPublic(v4At(2), depth: 1);
  // 2001::/23 (Teredo and other protocol assignments) and documentation.
  if (b[0] == 0x20 && b[1] == 0x01 && b[2] < 2) return false;
  if (startsWith(const [0x20, 0x01, 0x0d, 0xb8])) return false;
  if (startsWith(const [0x3f, 0xff]) && b[2] < 0x10) return false;
  // Only 2000::/3 is global unicast. This leaves out ::, ::1, fc00::/7,
  // fe80::/10, fec0::/10, ff00::/8 and the local NAT64 prefix 64:ff9b:1::/48.
  return b[0] & 0xe0 == 0x20;
}

/// Whether [address] is a metadata service of a cloud provider. Refused even
/// where the user allowed a private host.
bool isMetadataAddress(InternetAddress address) {
  final raw = address.rawAddress;
  final v4 = raw.length == 4 ? raw : raw.sublist(12);
  final text = '${v4[0]}.${v4[1]}.${v4[2]}.${v4[3]}';
  return text == '169.254.169.254' ||
      text == '169.254.170.2' ||
      text == '100.100.100.200' ||
      text == '168.63.129.16' ||
      address.address.toLowerCase() == 'fd00:ec2::254';
}

/// Why a URL cannot be requested by a tool, judging by its spelling alone; null
/// when it is fine. What the host resolves to is checked at connect time.
String? refusalOfUrl(Uri url, {bool isTrusted = false}) {
  if (url.scheme != 'http' && url.scheme != 'https') {
    return 'Only http and https URLs can be requested.';
  }
  if (url.userInfo.isNotEmpty) {
    return 'URLs with a user name or password are not accepted.';
  }
  final host = url.host.toLowerCase();
  if (host.isEmpty) return 'The URL has no host.';
  final address = InternetAddress.tryParse(host);
  if (address != null && isMetadataAddress(address)) return localTargetMessage;
  if (host.contains(':')) return null; // An IPv6 literal.
  if (!_hostName.hasMatch(host)) {
    return 'The host name contains characters that are not allowed.';
  }
  final labels = host.split('.')..removeWhere((label) => label.isEmpty);
  if (labels.isEmpty) return 'The URL has no host.';
  // 127.1, 2130706433, 0x7f000001 and 0177.0.0.1 are addresses for some
  // resolvers and names for others.
  if (_number.hasMatch(labels.last) && !_dottedQuad.hasMatch(host)) {
    return 'Write IP addresses in the usual form, such as 192.0.2.1.';
  }
  if (isTrusted) return null;
  if (localEndings.contains(labels.last) ||
      (labels.length == 1 && !_number.hasMatch(labels.last))) {
    return localTargetMessage;
  }
  return null;
}

/// Endings of names that no public name server knows.
const Set<String> localEndings = {
  'localhost', 'local', 'internal', 'lan', 'arpa', //
};

const String localTargetMessage =
    'Addresses on this phone or in the local network cannot be requested.';

final RegExp _hostName = RegExp(r'^[a-z0-9_.-]+$');
final RegExp _number = RegExp(r'^(?:\d+|0x[0-9a-f]*)$');
final RegExp _dottedQuad = RegExp(
  r'^(?:(?:0|[1-9]\d{0,2})\.){3}(?:0|[1-9]\d{0,2})\.?$',
);

/// Whether the host of [url] is written as an address that is not public.
bool isLocalLiteral(Uri url) {
  final address = InternetAddress.tryParse(url.host);
  return address != null && !isPublicAddress(address);
}

/// Whether [url] is in the network of the user, as far as its spelling tells.
bool isAtHome(Uri url) =>
    isLocalLiteral(url) || refusalOfUrl(url) == localTargetMessage;
