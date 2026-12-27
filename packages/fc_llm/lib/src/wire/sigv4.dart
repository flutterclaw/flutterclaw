import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:meta/meta.dart';

/// Access keys of an AWS account.
@immutable
final class AwsKeys {
  const AwsKeys({
    required this.accessKeyId,
    required this.secretAccessKey,
    this.sessionToken,
  });

  /// Parses `accessKeyId:secretAccessKey[:sessionToken]`.
  static AwsKeys? tryParse(String text) {
    final parts = text.trim().split(':');
    if (parts.length < 2 || parts[0].isEmpty || parts[1].isEmpty) return null;
    final token = parts.skip(2).join(':');
    return AwsKeys(
      accessKeyId: parts[0],
      secretAccessKey: parts[1],
      sessionToken: token.isEmpty ? null : token,
    );
  }

  final String accessKeyId;
  final String secretAccessKey;
  final String? sessionToken;
}

/// Signs a request with AWS Signature Version 4 and returns the headers to
/// add. [headers] are signed as given, together with the host and the date.
Map<String, String> signAwsRequest({
  required String method,
  required Uri uri,
  required List<int> body,
  required AwsKeys keys,
  required String region,
  required String service,
  required DateTime now,
  Map<String, String> headers = const {},
}) {
  final stamp = _timestamp(now);
  final day = stamp.substring(0, 8);
  final token = keys.sessionToken;
  final signed = {
    for (final MapEntry(:key, :value) in headers.entries)
      key.toLowerCase(): value.trim().replaceAll(RegExp(' +'), ' '),
    'host': uri.hasPort ? '${uri.host}:${uri.port}' : uri.host,
    'x-amz-date': stamp,
    'x-amz-security-token': ?token,
  };
  final names = signed.keys.toList()..sort();
  final signedNames = names.join(';');
  final canonical = [
    method,
    canonicalAwsPath(uri),
    _canonicalQuery(uri),
    for (final name in names) '$name:${signed[name]}',
    '',
    signedNames,
    '${sha256.convert(body)}',
  ].join('\n');
  final scope = '$day/$region/$service/aws4_request';
  final toSign = [
    'AWS4-HMAC-SHA256',
    stamp,
    scope,
    '${sha256.convert(utf8.encode(canonical))}',
  ].join('\n');
  var key = utf8.encode('AWS4${keys.secretAccessKey}') as List<int>;
  for (final part in [day, region, service, 'aws4_request']) {
    key = Hmac(sha256, key).convert(utf8.encode(part)).bytes;
  }
  final signature = Hmac(sha256, key).convert(utf8.encode(toSign));
  return {
    'x-amz-date': stamp,
    'x-amz-security-token': ?token,
    'authorization':
        'AWS4-HMAC-SHA256 Credential=${keys.accessKeyId}/$scope, '
        'SignedHeaders=$signedNames, Signature=$signature',
  };
}

/// The path as AWS computes it: every segment that was sent is encoded once
/// more. A model id such as `…-v1:0` therefore signs as `…-v1%3A0`.
@visibleForTesting
String canonicalAwsPath(Uri uri) {
  final path = uri.path.isEmpty ? '/' : uri.path;
  return path.split('/').map(_encode).join('/');
}

String _canonicalQuery(Uri uri) {
  final pairs = [
    for (final MapEntry(:key, value: values) in uri.queryParametersAll.entries)
      for (final value in values) '${_encode(key)}=${_encode(value)}',
  ]..sort();
  return pairs.join('&');
}

/// Percent-encodes everything but the unreserved characters of RFC 3986.
String _encode(String text) {
  final out = StringBuffer();
  for (final byte in utf8.encode(text)) {
    final unreserved =
        byte >= 0x30 && byte <= 0x39 ||
        byte >= 0x41 && byte <= 0x5a ||
        byte >= 0x61 && byte <= 0x7a ||
        const [0x2d, 0x2e, 0x5f, 0x7e].contains(byte);
    if (unreserved) {
      out.writeCharCode(byte);
    } else {
      out.write('%${byte.toRadixString(16).toUpperCase().padLeft(2, '0')}');
    }
  }
  return out.toString();
}

String _timestamp(DateTime now) {
  String two(int n) => n.toString().padLeft(2, '0');
  final t = now.toUtc();
  return '${t.year}${two(t.month)}${two(t.day)}'
      'T${two(t.hour)}${two(t.minute)}${two(t.second)}Z';
}
