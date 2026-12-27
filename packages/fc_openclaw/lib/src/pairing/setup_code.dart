import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import 'gateway_address.dart';

/// Why a text is not a usable setup code.
enum SetupCodeProblem {
  /// Not a setup code at all, or a damaged one.
  malformed,

  /// A link of the kind `https://host/j/...`, which sets up servers, not
  /// phones.
  serverLink,

  /// It was valid, but its time is over.
  expired,

  /// It asks for an unencrypted connection to a public address.
  unsafeAddress,
}

/// Thrown by [SetupCode.parse].
final class SetupCodeException extends FormatException {
  const SetupCodeException(this.problem, String message) : super(message);

  final SetupCodeProblem problem;
}

/// The invitation a gateway hands out as a QR code or a text to paste.
///
/// It holds the address and a token that can be used once, usually within ten
/// minutes. Treat it like a password.
@immutable
final class SetupCode {
  /// Throws [ArgumentError] unless there are one to eight [addresses].
  SetupCode({
    required Iterable<GatewayAddress> addresses,
    required this.bootstrapToken,
    this.expiresAt,
    this.tlsFingerprint,
  }) : addresses = List.unmodifiable(addresses) {
    if (this.addresses.isEmpty || this.addresses.length > maxAddresses) {
      throw ArgumentError.value(this.addresses.length, 'addresses.length');
    }
    if (bootstrapToken.trim().isEmpty) {
      throw ArgumentError.value('', 'bootstrapToken', 'must not be empty');
    }
  }

  /// Reads a code from a QR payload (`oc-pair://...`), from pasted text or
  /// from a URL that carries the code in its last path segment, its fragment
  /// or a `code` or `setupCode` query parameter.
  ///
  /// Throws [SetupCodeException]. An expired code is an error unless
  /// [allowExpired] is set.
  factory SetupCode.parse(
    String input, {
    Clock clock = const SystemClock(),
    bool allowExpired = false,
  }) {
    final code = _extract(input);
    final json = _decode(code);
    final token = json?.text('bootstrapToken')?.trim();
    final primary = _address(json?['url']);
    if (json == null || token == null || primary == null) {
      throw const SetupCodeException(
        SetupCodeProblem.malformed,
        'Not a setup code',
      );
    }
    final setup = SetupCode(
      addresses: _addresses(primary, json['urls']),
      bootstrapToken: token,
      expiresAt: _expiry(json['expiresAtMs']),
      tlsFingerprint: _fingerprint(json['tlsFingerprint']),
    );
    if (!allowExpired && setup.isExpired(clock)) {
      throw const SetupCodeException(
        SetupCodeProblem.expired,
        'The setup code has expired',
      );
    }
    if (!setup.addresses.any((a) => a.isSafe)) {
      throw const SetupCodeException(
        SetupCodeProblem.unsafeAddress,
        'The setup code points to an unencrypted public address',
      );
    }
    return setup;
  }

  static const maxAddresses = 8;
  static const _scheme = 'oc-pair://';

  /// The same gateway under different addresses, the preferred one first.
  final List<GatewayAddress> addresses;
  final String bootstrapToken;
  final DateTime? expiresAt;

  /// Lower-case hex SHA-256 of the certificate to expect, for a gateway with a
  /// self-signed one.
  final String? tlsFingerprint;

  bool isExpired(Clock clock) {
    final end = expiresAt;
    return end != null && !end.isAfter(clock.now());
  }

  /// The text to paste.
  String encode() {
    final json = jsonEncode(
      withoutNulls({
        'url': '${addresses.first}',
        'urls': addresses.length > 1 ? [for (final a in addresses) '$a'] : null,
        'bootstrapToken': bootstrapToken,
        'expiresAtMs': expiresAt?.millisecondsSinceEpoch,
        'tlsFingerprint': tlsFingerprint,
      }),
    );
    return base64UrlNoPad(utf8.encode(json));
  }

  /// The text to put into a QR code.
  String toQrPayload() => '$_scheme${encode()}';

  static String _extract(String input) {
    final text = input.replaceAll(RegExp(r'\s+'), '');
    if (text.toLowerCase().startsWith(_scheme)) {
      return text.substring(_scheme.length);
    }
    if (!text.contains('://')) return text;
    final uri = Uri.tryParse(text);
    if (uri == null) return '';
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segments.length >= 2 && segments[segments.length - 2] == 'j') {
      throw const SetupCodeException(
        SetupCodeProblem.serverLink,
        'This link adds a server, not a phone',
      );
    }
    final query = uri.queryParameters;
    final candidates = [
      ?query['setupCode'],
      ?query['code'],
      uri.fragment,
      ?segments.lastOrNull,
    ];
    return candidates.firstWhere((c) => _decode(c) != null, orElse: () => '');
  }

  static JsonMap? _decode(String code) {
    final body = code.replaceFirst(RegExp(r'=+$'), '');
    // The standard alphabet appears when a code was re-encoded on its way.
    final normalized = body.replaceAll('+', '-').replaceAll('/', '_');
    if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(normalized)) return null;
    try {
      return tryDecodeJsonObject(
        utf8.decode(base64UrlDecodeLenient(normalized)),
      );
    } on FormatException {
      return null;
    }
  }

  static GatewayAddress? _address(Object? value) =>
      value is String && value.contains('://')
      ? GatewayAddress.tryParse(value)
      : null;

  static List<GatewayAddress> _addresses(GatewayAddress primary, Object? urls) {
    if (urls == null) return [primary];
    if (urls is! List || urls.length > maxAddresses) {
      throw const SetupCodeException(
        SetupCodeProblem.malformed,
        'The setup code has a damaged address list',
      );
    }
    final all = <GatewayAddress>{primary, for (final u in urls) ?_address(u)};
    return all.take(maxAddresses).toList();
  }

  static DateTime? _expiry(Object? value) {
    if (value == null) return null;
    if (value is! int || value < 0 || value > 8640000000000000) {
      throw const SetupCodeException(
        SetupCodeProblem.malformed,
        'The setup code has a damaged expiry time',
      );
    }
    return DateTime.fromMillisecondsSinceEpoch(value, isUtc: true);
  }

  static String? _fingerprint(Object? value) {
    if (value == null) return null;
    final fingerprint = value is String ? normalizeTlsFingerprint(value) : null;
    // Ignoring a damaged pin would silently trust any certificate.
    if (fingerprint == null) {
      throw const SetupCodeException(
        SetupCodeProblem.malformed,
        'The setup code has a damaged certificate fingerprint',
      );
    }
    return fingerprint;
  }

  /// Never shows the token.
  @override
  String toString() => 'SetupCode(${addresses.first}, expires $expiresAt)';
}

/// [text] as 64 lower-case hex digits, or null if it is not a SHA-256
/// fingerprint. Accepts a `sha256:` prefix and colons between the bytes.
String? normalizeTlsFingerprint(String text) {
  final value = text.trim().replaceFirst(
    RegExp('^sha256:', caseSensitive: false),
    '',
  );
  final isHex = RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(value);
  final hasColons = RegExp(r'^(?:[0-9a-fA-F]{2}:){31}[0-9a-fA-F]{2}$')
      .hasMatch(value);
  if (!isHex && !hasColons) return null;
  return value.replaceAll(':', '').toLowerCase();
}
