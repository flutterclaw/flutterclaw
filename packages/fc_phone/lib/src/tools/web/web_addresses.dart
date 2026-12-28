import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart'
    show isMetadataAddress, isPublicAddress, localTargetMessage, refusalOfUrl;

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

  /// `host` or `host:port`, as [hostsOf] writes them. Asked every time, so a change of
  /// the user counts at once.
  final Set<String> Function() _allowedHosts;
  final HostLookup _lookup;
  final Clock _clock;

  /// For what the user can open. The agent passes it on.
  static const String _closed =
      '$localTargetMessage The user can allow a device at home in the settings '
      'of the app, under Advanced.';

  static Set<String> _nothing() => const {};

  /// The hosts at home that the user allows now, as [hostsOf] writes them.
  Set<String> get allowedHosts => _allowedHosts();

  /// What the user has written into the setting `web.local_hosts`, as
  /// [_allowedHosts] wants it. People also paste a whole address, of which only
  /// the host and the port count.
  static Set<String> hostsOf(Object? setting) => {
    if (setting is List<Object?>)
      for (final entry in setting.whereType<String>()) ?_hostOf(entry.trim()),
  };

  static String? _hostOf(String entry) {
    // An IPv6 address without a port needs no brackets.
    if (InternetAddress.tryParse(entry) != null) return _written(entry);
    // Without a scheme, port 80 is one that somebody has asked for.
    final url = Uri.tryParse(entry.contains('://') ? entry : '//$entry');
    if (url == null || url.host.isEmpty) return null;
    return url.hasPort ? _withPort(url.host, url.port) : _written(url.host);
  }

  /// Small letters, and an IPv6 address in the short form that browsers use.
  static String _written(String host) =>
      switch (InternetAddress.tryParse(host)) {
        final address? => InternetAddress.fromRawAddress(
          address.rawAddress,
        ).address,
        null => host.toLowerCase(),
      };

  static String _withPort(String host, int port) {
    final written = _written(host);
    return written.contains(':') ? '[$written]:$port' : '$written:$port';
  }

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
    if (refusal != null) {
      return refusalOfUrl(url, isTrusted: true) == null ? _closed : refusal;
    }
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
    return allowed.contains(_written(host)) ||
        allowed.contains(_withPort(host, port));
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
      found.isEmpty
          ? 'There is no server $host.'
          : found.every(isMetadataAddress)
          ? localTargetMessage
          : _closed,
    );
  }
}

final class WebAddressRefused implements Exception {
  const WebAddressRefused(this.message);

  final String message;

  @override
  String toString() => message;
}
