import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';

import '../../../server/request.dart';

/// [body] with an `ETag`, or `304 Not Modified` when the client has it already.
/// Clients poll these lists, so an unchanged one costs no transfer.
HttpReply conditionalJson(GatewayRequest request, Object? body) {
  final bytes = utf8.encode(jsonEncode(body));
  final tag = 'W/"${sha256.convert(bytes).toString().substring(0, 32)}"';
  final headers = {'etag': tag, 'cache-control': 'no-cache'};
  if (_matches(request.header('if-none-match'), tag)) {
    return HttpReply(304, headers: headers);
  }
  return HttpReply(
    200,
    headers: {'content-type': 'application/json; charset=utf-8', ...headers},
    body: bytes,
  );
}

/// The weak comparison of RFC 9110.
bool _matches(String? header, String tag) {
  if (header == null) return false;
  String strong(String value) {
    final trimmed = value.trim();
    return trimmed.startsWith('W/') ? trimmed.substring(2) : trimmed;
  }

  return header
      .split(',')
      .any((value) => value.trim() == '*' || strong(value) == strong(tag));
}
