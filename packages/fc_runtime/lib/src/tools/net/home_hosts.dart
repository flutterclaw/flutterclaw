import 'dart:io';

import '../../kernel/kernel.dart';
import 'address_guard.dart';
import 'safe_http.dart';

/// The devices in the home network that the user lets agents reach, from the
/// setting `web.local_hosts`: by name or address, with or without a port.
final class HomeHosts {
  const HomeHosts(this._allowed);

  /// Asked every time, so a change of the user counts at once.
  final Set<String> Function() _allowed;

  static HomeHosts of(Kernel kernel) => HomeHosts(
    () => hostsOf(kernel.setting<List<Object?>>('web.local_hosts', const [])),
  );

  /// The set as [allows] wants it, from what somebody has written. People also
  /// paste a whole address, of which only the host and the port count.
  static Set<String> hostsOf(Object? setting) => {
    if (setting is List<Object?>)
      for (final entry in setting.whereType<String>()) ?_hostOf(entry.trim()),
  };

  bool allows(String host, int port) {
    final allowed = _allowed();
    return allowed.isNotEmpty &&
        (allowed.contains(_written(host)) ||
            allowed.contains(_withPort(host, port)));
  }

  bool holds(Uri? url) => url != null && allows(url.host, url.port);

  /// How far a request for [url] may go: to that device, or to the internet. A
  /// page elsewhere cannot send it home.
  Reach reachOf(Uri url) =>
      holds(url) ? ConfiguredReach(url) : const PublicReach();

  /// What to tell the model about [error], with the way to allow a device that
  /// can be allowed.
  static String reasonOf(SafeHttpException error, Uri url) =>
      error.message != localTargetMessage ||
          error.wasSent ||
          refusalOfUrl(url, isTrusted: true) != null
      ? error.message
      : '$localTargetMessage The user can allow a device at home in the '
            'settings of the app, under Advanced.';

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
}
