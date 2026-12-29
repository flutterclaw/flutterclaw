import 'dart:io';

import 'package:fc_runtime/fc_runtime.dart' show isAtHome;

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

final class GoodAddress extends ReadAddress {
  const GoodAddress(this.url);

  final Uri url;

  /// Without encryption, as most servers at home are.
  bool get isPlain => url.isScheme('http');

  /// Whether everybody on the way could read along, because it leaves the network
  /// of the user without encryption. The screens say so, and use it all the same:
  /// not every server that somebody rents has a certificate.
  bool get isExposed => isPlain && !isAtHome(url);
}

/// Reads what somebody typed. Without `https://` or `http://`, a server at home
/// is reached without encryption and any other one with it.
ReadAddress readAddress(String text) {
  final typed = text.trim();
  if (typed.isEmpty || typed.contains(RegExp(r'\s'))) return const NoAddress();
  var url = Uri.tryParse(typed.contains('://') ? typed : 'https://$typed');
  if (url == null || !_isHost(url.host)) return const NoAddress();
  if (!typed.contains('://') && isAtHome(url)) {
    url = url.replace(scheme: 'http');
  }
  if (!url.isScheme('https') && !url.isScheme('http')) return const NoAddress();
  if (url.userInfo.isNotEmpty) return const AddressWithPassword();
  return GoodAddress(url);
}

bool _isHost(String host) =>
    host.isNotEmpty &&
    (InternetAddress.tryParse(host) != null ||
        RegExp(r'^[A-Za-z0-9_-]+(\.[A-Za-z0-9_-]+)*\.?$').hasMatch(host));
