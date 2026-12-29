import 'dart:io';

/// How to reach the servers that keep files. Only tests have another one.
base class MediaNet {
  const MediaNet();

  /// The host that has every file, when no other one is known.
  static const usual = 'mmg.whatsapp.net';

  static final RegExp _host = RegExp(
    r'^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)*$',
  );

  /// The address of [path] at [host], or null when that is not a server of
  /// WhatsApp. Whoever sends a file writes its path, so it must not lead anywhere
  /// else.
  Uri? place(String host, String path) {
    if (!_host.hasMatch(host) || !isPath(path)) return null;
    final uri = Uri.tryParse('https://$host$path');
    return uri != null && uri.host == host && mayAsk(uri) ? uri : null;
  }

  static bool isPath(String path) =>
      path.startsWith('/') && !path.startsWith('//') && !path.contains(r'\');

  /// Whether [uri] is at a server of WhatsApp.
  bool mayAsk(Uri uri) =>
      uri.scheme == 'https' &&
      uri.userInfo.isEmpty &&
      uri.port == 443 &&
      uri.host.endsWith('.whatsapp.net');

  /// A client for one file. It is closed after it, and leaves no connection behind
  /// that would wake the radio.
  HttpClient open() => HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    ..userAgent = null;
}
