import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:http/http.dart' as http;

import '../../api/refusal.dart';
import '../../kernel/kernel.dart';
import '../../kernel/refuse.dart';
import '../../tools/net/address_guard.dart';
import 'skill_hub_account.dart';

/// Asks the hub and the places it leads to, and nobody in the network at home.
final class SkillHttp {
  SkillHttp(this._kernel) : account = SkillHubAccount(_kernel.host.secrets);

  static const int _maxAnswerBytes = 1024 * 1024;
  static const int _maxArchiveBytes = 25 * 1024 * 1024;
  static const Duration _patience = Duration(seconds: 30);

  final Kernel _kernel;
  final SkillHubAccount account;

  Uri get hub =>
      Uri.parse(_kernel.setting('skills.hub_url', 'https://clawhub.ai'));

  Future<JsonMap> askHub(String path, Map<String, String> query) async {
    final answer = await get(
      hub.replace(path: path, queryParameters: query.isEmpty ? null : query),
      accept: 'application/json',
    );
    final json = tryDecodeJsonObject(
      utf8.decode(answer.bytes, allowMalformed: true),
    );
    // A refusal of the hub is an answer with a reason, whatever its status.
    if (json != null && (answer.status < 400 || json['ok'] == false)) {
      return json;
    }
    throw problemOf(answer.status, hub.host);
  }

  Future<Uint8List> download(Uri url) async {
    final answer = await get(
      url,
      maxBytes: _maxArchiveBytes,
      accept: 'application/zip, application/octet-stream',
    );
    if (answer.status == 200) return answer.bytes;
    throw problemOf(answer.status, url.host);
  }

  static RuntimeRefusal problemOf(int status, String host) => switch (status) {
    404 || 410 => notFound('reference', 'There is no such skill at $host.'),
    429 => downloadFailed('$host is busy. Try again in a few minutes.'),
    _ => downloadFailed('$host answered with an error ($status).'),
  };

  /// Follows redirects by hand, because every address on the way must be a
  /// public one with a certificate, apart from the hub the user configured.
  ///
  /// With a [token] the hub gets that one, otherwise the one of the account. If it
  /// does not know the latter any more, it is asked as by anybody.
  Future<({int status, Uint8List bytes})> get(
    Uri start, {
    required String accept,
    int maxBytes = _maxAnswerBytes,
    String? token,
  }) async {
    var isAnonymous = false;
    var url = start;
    for (var hop = 0; hop <= 5; hop++) {
      final isHub = url.origin == hub.origin;
      if (!isHub && (!url.isScheme('https') || isLocalLiteral(url)) ||
          refusalOfUrl(url, isTrusted: isHub) != null) {
        throw downloadFailed(
          'The download leads to an address that is not allowed.',
        );
      }
      try {
        final request = http.Request('GET', url)
          ..followRedirects = false
          ..headers['accept'] = accept
          ..headers['user-agent'] = 'FlutterClaw';
        final bearer = isAnonymous
            ? null
            : token ?? await account.tokenFor(url);
        if (bearer != null && url.origin == SkillHubAccount.origin) {
          request.headers['authorization'] = 'Bearer $bearer';
        }
        final response = await _kernel.http.send(request).timeout(_patience);
        if (response.statusCode == 401 && bearer != null && token == null) {
          await response.stream.listen(null).cancel();
          isAnonymous = true;
          continue;
        }
        final location = response.headers['location'];
        if (const {301, 302, 303, 307, 308}.contains(response.statusCode) &&
            location != null) {
          await response.stream.listen(null).cancel();
          url = url.resolve(location);
          continue;
        }
        return (
          status: response.statusCode,
          bytes: await _read(response, maxBytes),
        );
      } on TimeoutException {
        throw downloadFailed('${url.host} does not answer.');
      } on http.ClientException {
        throw downloadFailed('${url.host} cannot be reached.');
      } on IOException {
        throw downloadFailed('${url.host} cannot be reached.');
      } on FormatException {
        throw downloadFailed('${url.host} sent an answer that makes no sense.');
      }
    }
    throw downloadFailed('${start.host} redirects too often.');
  }

  static Future<Uint8List> _read(
    http.StreamedResponse response,
    int maxBytes,
  ) async {
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream.timeout(_patience)) {
      bytes.add(chunk);
      if (bytes.length > maxBytes) {
        throw downloadFailed(
          'The download is larger than ${maxBytes >> 20} MB.',
        );
      }
    }
    return bytes.takeBytes();
  }
}

RuntimeRefusal downloadFailed(String detail) => RuntimeRefusal(
  RefusalReason.invalidParams,
  field: 'reference',
  detail: detail,
);
