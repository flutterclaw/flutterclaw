import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/service_client.dart';

/// What the Bot API answered.
sealed class TelegramReply {}

final class TelegramOk extends TelegramReply {
  TelegramOk(this.result);

  final Object? result;

  JsonMap get object => asJsonMap(result) ?? const {};
}

final class TelegramError extends TelegramReply {
  TelegramError(
    this.status,
    this.description, {
    this.retryAfter,
    this.migrateTo,
  });

  final int status;

  /// What Telegram said, without the token.
  final String description;
  final Duration? retryAfter;

  /// The new id of a group that became a supergroup.
  final int? migrateTo;

  /// Whether another program asked for the updates of the bot at the same time.
  bool get isConflict => status == 409 && !saysAny(const ['webhook']);

  bool saysAny(List<String> words) {
    final said = description.toLowerCase();
    return words.any(said.contains);
  }

  /// The same failure as the owner should read it, unless it [isConflict].
  ChannelProblem get problem {
    if (status == 401 || status == 404) {
      return const ChannelProblem.needsOwner(
        'Telegram rejected the bot token. Copy it again from @BotFather.',
        fault: ChannelFault.tokenRejected,
      );
    }
    if (status == 409) {
      return const ChannelProblem.needsOwner(
        'A webhook is set for this bot, so another service receives its '
        'messages. Turn on "Use the bot only here", or create a separate bot '
        'for this phone in @BotFather.',
        fault: ChannelFault.webhookSet,
      );
    }
    if (status == 429 || retryAfter != null) {
      return ChannelProblem.passing(
        'Telegram asks to wait before the next request.',
        fault: ChannelFault.rateLimited,
        retryAfter: retryAfter,
      );
    }
    if (status == 403) {
      return ChannelProblem.needsOwner(
        'Telegram refused the bot: $description',
        fault: ChannelFault.refused,
      );
    }
    return ChannelProblem.passing('Telegram answered $status: $description');
  }
}

/// The Bot API of one bot. The token is part of every address, so no address
/// and no error of the underlying connection ever leaves this class.
final class TelegramApi {
  /// A [token] that is not shaped like one is dropped, because with a slash or
  /// a question mark in it the requests would go to another address.
  TelegramApi({required this._http, required String token, required this._base})
    : _token = _shape.hasMatch(token) ? token : '';

  static final _shape = RegExp(r'^[0-9]+:[A-Za-z0-9_-]+$');

  final ServiceClient _http;
  final String _token;
  final Uri _base;

  bool get hasToken => _token.isNotEmpty;

  String redact(String text) => redactSecrets(
    _token.isEmpty ? text : text.replaceAll(_token, '[redacted]'),
  );

  /// Calls [method]. With [files] the parameters travel as form fields, the
  /// ones that are not text as JSON.
  ///
  /// Throws [ServiceUnreachable] or [CancelledException].
  Future<TelegramReply> call(
    String method, {
    JsonMap params = const {},
    List<ServiceFile>? files,
    Duration timeout = const Duration(seconds: 30),
    required CancelToken cancel,
  }) async {
    final present = withoutNulls(params);
    final reply = await _http.send(
      'POST',
      _url(['bot$_token', method]),
      json: files == null ? present : null,
      form: files == null
          ? null
          : {
              for (final MapEntry(:key, :value) in present.entries)
                key: value is String ? value : jsonEncode(value),
            },
      files: files,
      timeout: timeout,
      cancel: cancel,
    );
    final body = reply.json;
    if (reply.isOk && body.flag('ok')) return TelegramOk(body['result']);
    final parameters = body.object('parameters');
    final wait =
        parameters?.integer('retry_after') ??
        int.tryParse(reply.headers['retry-after'] ?? '');
    // An answer that says neither yes nor no, such as the page of a captive
    // portal with status 200, tells nothing about what happened.
    return TelegramError(
      body.integer('error_code') ?? (reply.isOk ? 502 : reply.status),
      redact(body.str('description') ?? 'Unexpected answer (${reply.status})'),
      retryAfter: wait == null ? null : Duration(seconds: wait),
      migrateTo: parameters?.integer('migrate_to_chat_id'),
    );
  }

  /// The content of a file the Bot API named `file_path`.
  Stream<List<int>> download(String path, {required CancelToken cancel}) =>
      _http.download(
        _url(['file', 'bot$_token', ...path.split('/')]),
        maxBytes: 20 << 20,
        cancel: cancel,
      );

  Uri _url(List<String> segments) => _base.replace(
    pathSegments: [
      ..._base.pathSegments.where((segment) => segment.isNotEmpty),
      ...segments,
    ],
  );
}
