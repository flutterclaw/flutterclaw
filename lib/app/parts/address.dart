import 'dart:io';

/// What a typed address amounts to.
sealed class ReadAddress {
  const ReadAddress();
}

/// Nothing to connect to.
final class NoAddress extends ReadAddress {
  const NoAddress();
}

/// A password in the address would be stored and shown like any address.
final class AddressWithPassword extends ReadAddress {
  const AddressWithPassword();
}

/// Without encryption to a server outside of the local network, where everybody
/// on the way could read along.
final class AddressNotPrivate extends ReadAddress {
  const AddressNotPrivate();
}

final class GoodAddress extends ReadAddress {
  const GoodAddress(this.url);

  final Uri url;

  /// Plain HTTP, which only a server in the local network gets.
  bool get isPlain => url.isScheme('http');
}

/// Reads what somebody typed. Without `https://` or `http://`, a server at home
/// is reached without encryption and any other one with it.
ReadAddress readAddress(String text) {
  final typed = text.trim();
  if (typed.isEmpty || typed.contains(RegExp(r'\s'))) return const NoAddress();
  var url = Uri.tryParse(typed.contains('://') ? typed : 'https://$typed');
  if (url == null || !_isHost(url.host)) return const NoAddress();
  if (!typed.contains('://') && isHomeHost(url.host)) {
    url = url.replace(scheme: 'http');
  }
  if (!url.isScheme('https') && !url.isScheme('http')) return const NoAddress();
  if (url.userInfo.isNotEmpty) return const AddressWithPassword();
  if (url.isScheme('http') && !isHomeHost(url.host)) {
    return const AddressNotPrivate();
  }
  return GoodAddress(url);
}

bool _isHost(String host) =>
    host.isNotEmpty &&
    (InternetAddress.tryParse(host) != null ||
        RegExp(r'^[A-Za-z0-9_-]+(\.[A-Za-z0-9_-]+)*\.?$').hasMatch(host));

/// Whether [host] is this phone, the local network or a private one such as
/// Tailscale.
bool isHomeHost(String host) {
  final name = host.toLowerCase();
  final address = InternetAddress.tryParse(name.split('%').first);
  if (address == null) {
    return name == 'localhost' ||
        !name.contains('.') ||
        const [
          '.local',
          '.lan',
          '.home.arpa',
          '.internal',
          '.ts.net',
        ].any(name.endsWith);
  }
  if (address.isLoopback) return true;
  final bytes = address.rawAddress;
  if (bytes.length == 4) {
    final [a, b, _, _] = bytes;
    return a == 10 ||
        (a == 172 && b >= 16 && b < 32) ||
        (a == 192 && b == 168) ||
        (a == 169 && b == 254) ||
        (a == 100 && b >= 64 && b < 128);
  }
  return bytes[0] & 0xfe == 0xfc || (bytes[0] == 0xfe && bytes[1] >= 0x80);
}
