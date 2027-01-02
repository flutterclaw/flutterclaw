import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:http/http.dart' as http;

import '../../api/refusal.dart';
import '../../api/skill_fault.dart';
import '../../kernel/kernel.dart';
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
    // A refusal of the hub is an answer with a reason, whatever its status,
    // unless it is only overloaded.
    if (json != null &&
        (answer.status < 400 || answer.status < 500 && json['ok'] == false) &&
        answer.status != 429) {
      return json;
    }
    throw problemOf(answer, hub.host);
  }

  Future<Uint8List> download(Uri url) async {
    final answer = await get(
      url,
      maxBytes: _maxArchiveBytes,
      accept: 'application/zip, application/octet-stream',
    );
    if (answer.status == 200) return answer.bytes;
    throw problemOf(answer, url.host);
  }

  static RuntimeRefusal problemOf(SkillAnswer answer, String host) {
    final wait = answer.wait;
    return switch (answer.status) {
      404 ||
      410 => SkillFault.missing.refusal('There is no such skill at $host.'),
      429 ||
      503 when answer.status == 429 || wait != null => SkillFault.busy.refusal(
        '$host is busy. Try again in '
        '${wait == null ? 'a few minutes' : '${wait.inSeconds} s'}.',
        wait: wait,
      ),
      final status =>
        (status >= 400 && status < 500
                ? SkillFault.withheld
                : SkillFault.unreachable)
            .refusal('$host answered with an error ($status).'),
    };
  }

  /// What the header `Retry-After` says: seconds, or a date.
  Duration? _waitOf(String? header) {
    if (header == null) return null;
    Duration wait;
    if (int.tryParse(header.trim()) case final seconds?) {
      wait = Duration(seconds: seconds);
    } else {
      try {
        wait = HttpDate.parse(header).difference(_kernel.now);
      } on HttpException {
        return null;
      }
    }
    return wait.inSeconds > 0 ? wait : null;
  }

  /// Follows redirects by hand, because every address on the way must be a
  /// public one with a certificate, apart from the hub the user configured.
  ///
  /// With a [token] the hub gets that one, otherwise the one of the account. If it
  /// does not know the latter any more, it is asked as by anybody.
  Future<SkillAnswer> get(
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
        throw SkillFault.withheld.refusal(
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
          wait: _waitOf(response.headers['retry-after']),
        );
      } on TimeoutException {
        throw SkillFault.unreachable.refusal('${url.host} does not answer.');
      } on http.ClientException {
        throw SkillFault.unreachable.refusal('${url.host} cannot be reached.');
      } on IOException {
        throw SkillFault.unreachable.refusal('${url.host} cannot be reached.');
      } on FormatException {
        throw SkillFault.unreachable.refusal(
          '${url.host} sent an answer that makes no sense.',
        );
      }
    }
    throw SkillFault.unreachable.refusal('${start.host} redirects too often.');
  }

  static Future<Uint8List> _read(
    http.StreamedResponse response,
    int maxBytes,
  ) async {
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream.timeout(_patience)) {
      bytes.add(chunk);
      if (bytes.length > maxBytes) {
        throw SkillFault.tooLarge.refusal(
          'The download is larger than ${maxBytes >> 20} MB.',
        );
      }
    }
    return bytes.takeBytes();
  }
}

/// [wait] is how long the server wants to be left alone.
typedef SkillAnswer = ({int status, Uint8List bytes, Duration? wait});
