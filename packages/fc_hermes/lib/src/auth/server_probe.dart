import 'package:fc_core/fc_core.dart';

import '../connection/failure.dart';
import '../http/gateway_address.dart';
import '../http/transport.dart';

/// What a server says about itself to anybody.
final class HermesServerStatus {
  const HermesServerStatus({
    required this.version,
    required this.requiresSignIn,
    this.supportsBrowserSignIn = false,
    this.providers = const [],
    this.installId,
    this.isHealthy = true,
    this.gatewayState,
    this.raw = const {},
  });

  final String version;

  /// False for servers that only listen on their own machine and want their
  /// access key.
  final bool requiresSignIn;

  /// The server can sign in an app through the browser. If it requires
  /// sign-in without this, only an access key works.
  final bool supportsBrowserSignIn;
  final List<HermesSignInProvider> providers;

  /// Recognises the same server at another address. Only known when signed in.
  final String? installId;
  final bool isHealthy;

  /// `running`, `starting`, …
  final String? gatewayState;
  final JsonMap raw;
}

/// One way to sign in at a server.
final class HermesSignInProvider {
  const HermesSignInProvider({
    required this.name,
    required this.label,
    this.usesPassword = false,
  });

  final String name;
  final String label;
  final bool usesPassword;
}

/// Finds out whether an address belongs to a Hermes server and how to get in.
final class HermesServerProbe {
  HermesServerProbe(this._transportFor);

  static const Duration timeout = Duration(seconds: 8);

  final HermesTransport Function(GatewayAddress address) _transportFor;

  /// Asks [address]. If its scheme was a guess, the other one gets a chance
  /// too, so the result says which address worked.
  ///
  /// Throws a [HermesFailure] that says what is wrong.
  Future<({GatewayAddress address, HermesServerStatus status})> find(
    GatewayAddress address,
  ) async {
    try {
      return (address: address, status: await ask(address));
    } on HermesFailure catch (failure) {
      if (!address.schemeWasGuessed || !_mayBeScheme(failure)) rethrow;
      final other = address.withScheme(address.isEncrypted ? 'http' : 'https');
      try {
        return (address: other, status: await ask(other));
      } on HermesFailure {
        // The first answer is about the address the user meant.
        throw failure;
      }
    }
  }

  Future<HermesServerStatus> ask(GatewayAddress address) async {
    final transport = _transportFor(address);
    try {
      return await read(transport);
    } finally {
      transport.close();
    }
  }

  /// Reads the status over a transport that is already there. With credentials
  /// in it the answer has more.
  static Future<HermesServerStatus> read(HermesTransport transport) async {
    final reply = await transport.send(
      HttpCall('GET', '/api/status'),
      timeout: timeout,
    );
    final json = statusOf(reply);
    final requiresSignIn = json.flag('auth_required');
    return HermesServerStatus(
      version: json.str('version') ?? '',
      requiresSignIn: requiresSignIn,
      supportsBrowserSignIn: json.strings('auth_flows').contains('native_pkce'),
      providers: requiresSignIn
          ? await _providers(transport, json.strings('auth_providers'))
          : const [],
      installId: json.text('install_id'),
      isHealthy: json.str('overall') != 'degraded',
      gatewayState: json.text('gateway_state'),
      raw: json,
    );
  }

  /// The status object in [reply], or the reason why there is none.
  static JsonMap statusOf(HttpReply reply) {
    final json = reply.jsonObject;
    if (reply.isOk &&
        json != null &&
        json.str('version') != null &&
        json.boolean('auth_required') != null) {
      return json;
    }
    throw failureOf(reply) ??
        HermesFailure(
          HermesFailureKind.wrongAddress,
          status: reply.status,
          detail: 'The answer is not from a Hermes server',
        );
  }

  /// What a refusal says about the address, for replies that no Hermes
  /// endpoint sends. Null for the others.
  static HermesFailure? failureOf(HttpReply reply) {
    final status = reply.status;
    if (status >= 300 && status < 400 && status != 304) {
      return HermesFailure(
        HermesFailureKind.redirected,
        status: status,
        redirectedTo: _redirectOf(reply),
      );
    }
    if (status == 400 && reply.text.contains('Invalid Host header')) {
      return HermesFailure(
        HermesFailureKind.wrongAddress,
        status: status,
        detail: 'The server does not accept this name for itself',
      );
    }
    // Overloaded or broken for now, whoever says so. Proxies have numbers of
    // their own beyond 504 for a server they cannot reach.
    if (status >= 500 || status == 429 || status == 408) {
      return HermesFailure(HermesFailureKind.serverBusy, status: status);
    }
    if (reply.headers['content-type']?.contains('text/html') ?? false) {
      return HermesFailure(
        HermesFailureKind.wrongAddress,
        status: status,
        detail: 'A web page answered instead of a Hermes server',
      );
    }
    return null;
  }

  /// Without the query, where servers repeat what they were sent, including an
  /// access key.
  static Uri? _redirectOf(HttpReply reply) {
    final target = Uri.tryParse(reply.headers['location'] ?? '');
    if (target == null || target.host.isEmpty) return null;
    return Uri(
      scheme: target.scheme.isEmpty ? null : target.scheme,
      host: target.host,
      port: target.hasPort ? target.port : null,
      path: target.path,
    );
  }

  /// Labels are nice to have: without them the names do.
  static Future<List<HermesSignInProvider>> _providers(
    HermesTransport transport,
    List<String> names,
  ) async {
    try {
      final reply = await transport.send(
        HttpCall('GET', '/api/auth/providers'),
        timeout: timeout,
      );
      final listed = [
        for (final item
            in reply.jsonObject?.objects('providers') ?? const <JsonMap>[])
          if (item.text('name') case final String name)
            HermesSignInProvider(
              name: name,
              label: item.text('display_name') ?? name,
              usesPassword: item.flag('supports_password'),
            ),
      ];
      if (reply.isOk && listed.isNotEmpty) return listed;
    } on HermesFailure {
      // Fall through to the names from the status.
    }
    return [
      for (final name in names) HermesSignInProvider(name: name, label: name),
    ];
  }

  static bool _mayBeScheme(HermesFailure failure) => switch (failure.kind) {
    HermesFailureKind.tls ||
    HermesFailureKind.unreachable ||
    HermesFailureKind.wrongAddress ||
    HermesFailureKind.protocolError => true,
    _ => false,
  };
}
