import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

/// Proof Key for Code Exchange, RFC 7636, always with S256.
@immutable
final class Pkce {
  const Pkce(this.verifier);

  factory Pkce.random() => Pkce(randomToken());

  final String verifier;

  String get challenge =>
      base64UrlNoPad(sha256.convert(ascii.encode(verifier)).bytes);
}
