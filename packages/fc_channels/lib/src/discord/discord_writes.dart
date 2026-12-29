import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../adapter/service_client.dart';
import '../shared/send_trouble.dart';
import 'discord_api.dart';
import 'discord_nonces.dart';
import 'discord_replies.dart';

/// A request that did not put the content where it belongs.
final class DiscordWriteFailed implements Exception {
  const DiscordWriteFailed(
    this.reason,
    this.outcome, {
    this.mayHaveArrived = false,
  });

  final String reason;
  final SendOutcome outcome;

  /// Whether Discord may have done it nevertheless.
  final bool mayHaveArrived;

  @override
  String toString() => reason;
}

/// The requests that create, change and delete messages of the bot.
final class DiscordWrites {
  DiscordWrites(this._api, this._replies, this._nonces, this._phrases);

  /// An embed makes Discord fetch an address the model wrote, which can carry
  /// private data out without anybody opening it.
  static const _suppressEmbeds = 1 << 2;
  static const _suppressNotifications = 1 << 12;

  /// Users can be pinged, everyone, here and roles never.
  static const _allowedMentions = {
    'parse': ['users'],
    'replied_user': true,
  };

  static final _snowflake = RegExp(r'^\d+$');

  final DiscordApi _api;
  final DiscordReplies _replies;
  final DiscordNonces _nonces;
  final PhrasesNow _phrases;

  /// Creates a message and returns its id.
  ///
  /// Safe to repeat: see [DiscordNonces]. That is why a lost answer is deferred
  /// and not uncertain.
  Future<String> post(
    String channel,
    String content, {
    List<ServiceFile> files = const [],
    String? replyTo,
    bool isSilent = false,
    List<JsonMap>? components,
    required CancelToken cancel,
  }) async {
    final key = canonicalJson([
      channel,
      replyTo,
      content,
      for (final file in files) [file.name, file.bytes.length],
    ]);
    final nonce = _nonces.take(key);
    if (nonce == null) {
      throw _failed(SendTrouble.unconfirmed, SendUncertain.new);
    }
    try {
      return _idOf(
        await _write(
          'POST',
          ['channels', channel, 'messages'],
          {
            ..._content(content, components),
            'nonce': nonce.value,
            'enforce_nonce': true,
            if (isSilent) 'flags': _suppressEmbeds | _suppressNotifications,
            if (replyTo != null && _snowflake.hasMatch(replyTo))
              'message_reference': {
                'message_id': replyTo,
                'fail_if_not_exists': false,
              },
          },
          files: files,
          cancel: cancel,
        ),
      );
    } on DiscordWriteFailed catch (failure) {
      _nonces.unconfirmed(key, nonce, mayHaveArrived: failure.mayHaveArrived);
      rethrow;
    }
  }

  /// Answers a deferred command in place of its "thinking" sign. Null when
  /// there is none to answer or its token no longer works.
  Future<String?> answerCommand(
    String channel,
    String? replyTo,
    String content, {
    List<ServiceFile> files = const [],
    List<JsonMap>? components,
    required CancelToken cancel,
  }) async {
    final waiting = _replies.claim(channel, replyTo);
    if (waiting == null) return null;
    try {
      final reply = await _write(
        'PATCH',
        _webhook(waiting, '@original'),
        _content(content, components),
        files: files,
        authorized: false,
        cancel: cancel,
      );
      if (_isDeadToken(reply)) return null;
      final id = _idOf(reply);
      _replies.created(id, waiting);
      return id;
    } on DiscordWriteFailed {
      // The edit is idempotent, so the retry may take the same way.
      _replies.release(waiting);
      rethrow;
    }
  }

  static JsonMap _content(String content, List<JsonMap>? components) => {
    if (content.isNotEmpty) 'content': content,
    'flags': _suppressEmbeds,
    'allowed_mentions': _allowedMentions,
    'components': ?components,
  };

  /// Sends a message, as a form when it has [files].
  Future<ServiceReply> _write(
    String method,
    List<String> route,
    JsonMap body, {
    List<ServiceFile> files = const [],
    bool authorized = true,
    required CancelToken cancel,
  }) {
    final form = files.isEmpty
        ? null
        : {
            'payload_json': jsonEncode({
              ...body,
              'attachments': [
                for (final (index, file) in files.indexed)
                  {'id': index, 'filename': file.name},
              ],
            }),
          };
    return _guard(
      cancel,
      () => _api.call(
        method,
        route,
        json: form == null ? body : null,
        form: form,
        files: form == null ? null : files,
        authorized: authorized,
        timeout: Duration(seconds: form == null ? 20 : 120),
        cancel: cancel,
      ),
    );
  }

  /// Replaces the content of a message. False when that is not possible, as with
  /// a message that is gone.
  Future<bool> edit(
    String channel,
    String messageId,
    String content, {
    List<JsonMap>? components,
    required CancelToken cancel,
  }) async {
    final reply = await _change(
      'PATCH',
      channel,
      messageId,
      _content(content, components),
      cancel,
    );
    if (reply.isOk) return true;
    final failure = _rejected(reply);
    if (failure.outcome is SendRefused) return false;
    throw failure;
  }

  Future<void> delete(
    String channel,
    String messageId, {
    required CancelToken cancel,
  }) async {
    final reply = await _change('DELETE', channel, messageId, null, cancel);
    _replies.forget(messageId);
    if (!reply.isOk && reply.status != 404) throw _rejected(reply);
  }

  /// Puts a reaction of the bot on a message, or takes it away.
  Future<void> react(
    String channel,
    String messageId,
    String sign, {
    bool isThere = true,
    required CancelToken cancel,
  }) async {
    final reply = await _guard(
      cancel,
      () => _api.call(isThere ? 'PUT' : 'DELETE', [
        'channels',
        channel,
        'messages',
        messageId,
        'reactions',
        sign,
        '@me',
      ], cancel: cancel),
    );
    if (!reply.isOk && (isThere || reply.status != 404)) throw _rejected(reply);
  }

  /// Through the token of the command that created the message while it
  /// works, and as the bot otherwise.
  Future<ServiceReply> _change(
    String method,
    String channel,
    String messageId,
    Object? body,
    CancelToken cancel,
  ) async {
    final waiting = _replies.forMessage(messageId);
    if (waiting != null) {
      final reply = await _guard(
        cancel,
        () => _api.call(
          method,
          _webhook(waiting, messageId),
          json: body,
          authorized: false,
          cancel: cancel,
        ),
      );
      if (!_isDeadToken(reply)) return reply;
      _replies.forget(messageId);
    }
    return _guard(
      cancel,
      () => _api.call(
        method,
        ['channels', channel, 'messages', messageId],
        json: body,
        cancel: cancel,
      ),
    );
  }

  static List<String> _webhook(PendingReply to, String messageId) => [
    'webhooks',
    to.applicationId,
    to.token,
    'messages',
    messageId,
  ];

  static bool _isDeadToken(ServiceReply reply) =>
      reply.status == 401 || reply.status == 403 || reply.status == 404;

  String _idOf(ServiceReply reply) {
    if (!reply.isOk) throw _rejected(reply);
    final id = reply.json.str('id');
    if (id == null) {
      throw _failed(
        SendTrouble.unconfirmed,
        SendDeferred.new,
        mayHaveArrived: true,
      );
    }
    return id;
  }

  Future<ServiceReply> _guard(
    CancelToken cancel,
    Future<ServiceReply> Function() request,
  ) async {
    if (cancel.isCancelled) {
      throw _failed(SendTrouble.interrupted, SendDeferred.new);
    }
    try {
      return await request();
    } on ServiceUnreachable catch (error) {
      throw _failed(
        SendTrouble.unreachable,
        SendDeferred.new,
        details: error.reason,
        mayHaveArrived: error.mayHaveArrived,
      );
    } on CancelledException {
      throw _failed(
        SendTrouble.interrupted,
        SendDeferred.new,
        mayHaveArrived: true,
      );
    } on DiscordRateLimited catch (error) {
      throw DiscordWriteFailed(
        '$error',
        SendDeferred(
          SendTrouble.mustWait.words(_phrases()),
          retryAfter: error.retryAfter,
        ),
      );
    }
  }

  DiscordWriteFailed _rejected(ServiceReply reply) {
    final details = reply.json.str('message') ?? 'HTTP ${reply.status}';
    return switch (reply.status) {
      400 ||
      403 ||
      404 ||
      413 => _failed(SendTrouble.refused, SendRefused.new, details: details),
      401 => _failed(SendTrouble.signInRefused, SendDeferred.new),
      _ => _failed(
        SendTrouble.refused,
        SendDeferred.new,
        details: details,
        mayHaveArrived: reply.status >= 500,
      ),
    };
  }

  DiscordWriteFailed _failed(
    SendTrouble trouble,
    SendOutcome Function(String reason) outcome, {
    String details = '',
    bool mayHaveArrived = false,
  }) => DiscordWriteFailed(
    // The log is in English.
    [trouble.name, if (details.isNotEmpty) details].join(': '),
    outcome(trouble.words(_phrases(), details: details)),
    mayHaveArrived: mayHaveArrived,
  );
}
