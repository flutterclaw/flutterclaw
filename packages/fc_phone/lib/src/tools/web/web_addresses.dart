import 'dart:io';

import 'package:fc_core/fc_core.dart';
// The rules must be those of the web tools of the runtime, not a copy of them.
// ignore: implementation_imports
import 'package:fc_runtime/src/tools/net/address_guard.dart';

/// Finds the addresses of a host. Injected in tests.
typedef HostLookup = Future<List<InternetAddress>> Function(String host);

/// Where pages may come from: public servers, and hosts of the local network
/// that the user allowed.
final class WebAddresses {
  WebAddresses({
    this._allowedHosts = _nothing,
    HostLookup? lookup,
    this._clock = const SystemClock(),
  }) : _lookup = lookup ?? InternetAddress.lookup;

  /// `host` or `host:port`, in small letters. Asked every time, so a change of
  /// the user counts at once.
  final Set<String> Function() _allowedHosts;
  final HostLookup _lookup;
  final Clock _clock;

  static Set<String> _nothing() => const {};

  /// A page has many parts from the same few hosts. The gate asks again when it
  /// connects, so an old answer is no way around it.
  static const Duration _memory = Duration(seconds: 30);
  final Map<String, ({Duration at, String? refusal})> _known = {};

  Future<bool> allows(Uri address) async => await refusalOf(address) == null;

  /// Why nothing may be loaded from [address], or null when it may.
  Future<String?> refusalOf(Uri address) async {
    switch (address.scheme) {
      // Made by the page itself. Nothing is loaded.
      case 'about' when const {'blank', 'srcdoc'}.contains(address.path):
      case 'data' || 'blob':
        return null;
      case 'http' || 'https' || 'ws' || 'wss':
        break;
      default:
        return 'Only http and https addresses can be opened.';
    }
    final url = address.replace(
      scheme: const {'https', 'wss'}.contains(address.scheme)
          ? 'https'
          : 'http',
    );
    final isTrusted = isAllowedByUser(url.host, url.port);
    final refusal = refusalOfUrl(url, isTrusted: isTrusted);
    if (refusal != null) return refusal;
    final key = '${url.host.toLowerCase()} $isTrusted';
    final now = _clock.elapsed();
    if (_known[key] case (:final at, :final refusal) when now - at < _memory) {
      return refusal;
    }
    String? found;
    try {
      await resolve(url.host, url.port);
    } on WebAddressRefused catch (error) {
      found = error.message;
    }
    if (_known.length > 500) _known.clear();
    _known[key] = (at: now, refusal: found);
    return found;
  }

  bool isAllowedByUser(String host, int port) {
    final allowed = _allowedHosts();
    if (allowed.isEmpty) return false;
    final name = host.toLowerCase();
    return allowed.contains(name) || allowed.contains('$name:$port');
  }

  /// The addresses of [host] that may be connected to; never empty.
  Future<List<InternetAddress>> resolve(String host, int port) async {
    final isTrusted = isAllowedByUser(host, port);
    final literal = InternetAddress.tryParse(host);
    final List<InternetAddress> found;
    if (literal != null) {
      found = [literal];
    } else {
      try {
        found = await _lookup(host);
      } on SocketException {
        throw WebAddressRefused('There is no server $host.');
      }
    }
    final usable = [
      for (final address in found)
        if (!isMetadataAddress(address) &&
            (isTrusted || isPublicAddress(address)))
          address,
    ];
    if (usable.isNotEmpty) return usable;
    throw WebAddressRefused(
      found.isEmpty ? 'There is no server $host.' : localTargetMessage,
    );
  }
}

final class WebAddressRefused implements Exception {
  const WebAddressRefused(this.message);

  final String message;

  @override
  String toString() => message;
}
