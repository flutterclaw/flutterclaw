import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../adapter/service_client.dart';
import '../shared/send_trouble.dart';
import 'slack_api.dart';
import 'slack_replies.dart';

/// A request that did not put the content where it belongs.
final class SlackWriteFailed implements Exception {
  const SlackWriteFailed(this.reason, this.outcome, {this.code});

  final String reason;
  final SendOutcome outcome;

  /// The error code of Slack, when it gave one.
  final String? code;

  @override
  String toString() => reason;
}

/// The requests that create, change and delete messages of the bot.
final class SlackWrites {
  SlackWrites(this._api, this._http, this._replies, this._phrases);

  /// Error codes that come with a state that ends by itself.
  static const _passingErrors = {
    // The network of the phone is not one the workspace allows.
    'accesslimited',
    'external_channel_migrating',
    'message_limit_exceeded',
    'request_timeout',
    'service_unavailable',
    'team_added_to_org',
  };

  final SlackApi _api;
  final ServiceClient _http;
  final SlackReplies _replies;
  final PhrasesNow _phrases;

  /// Posts Markdown, or [blocks] with [text] as what notifications show, and
  /// returns the time of the message, which is its id.
  ///
  /// With [mayRespond], a channel the bot cannot post to is answered through
  /// the address of the slash command [replyTo]. Such an answer cannot be edited
  /// later.
  Future<String> post(
    String channel, {
    String? markdown,
    String? text,
    List<JsonMap>? blocks,
    String? threadTs,
    bool mayRespond = false,
    String? replyTo,
    required CancelToken cancel,
  }) async {
    try {
      final reply = await run(
        () => _api.call(
          'chat.postMessage',
          arguments: {
            'channel': channel,
            'thread_ts': threadTs,
            'markdown_text': markdown,
            'text': text,
            'blocks': blocks,
            'unfurl_links': false,
            'unfurl_media': false,
          },
          cancel: cancel,
        ),
        mayDuplicate: true,
        cancel: cancel,
      );
      final ts = reply.json.str('ts');
      if (ts == null) {
        throw _failed(SendTrouble.unconfirmed, SendUncertain.new);
      }
      return ts;
    } on SlackWriteFailed catch (failure) {
      // A slash command can be used where the bot cannot post.
      if (!mayRespond ||
          (failure.code != 'not_in_channel' &&
              failure.code != 'channel_not_found')) {
        rethrow;
      }
      final url = _replies.take(channel, replyTo);
      if (url == null) rethrow;
      await _respond(url, markdown ?? text ?? '', blocks, cancel);
      return 'response';
    }
  }

  /// Shows [markdown] only to [person], who used the command [replyTo] in
  /// [channel]: through its address, and as a message of the bot when that does
  /// not work any more. Nobody can find, change or delete it later.
  Future<String> whisper(
    String channel,
    String person,
    String markdown, {
    String? threadTs,
    String? replyTo,
    required CancelToken cancel,
  }) async {
    if (replyTo != null) {
      if (_replies.take(channel, replyTo) case final url?) {
        try {
          await _respond(url, markdown, null, cancel);
          return 'response';
        } on SlackWriteFailed catch (failure) {
          // Otherwise it may have arrived, or can go there later.
          if (failure.outcome is! SendRefused) rethrow;
        }
      }
    }
    final reply = await run(
      () => _api.call(
        'chat.postEphemeral',
        arguments: {
          'channel': channel,
          'user': person,
          'thread_ts': threadTs,
          'text': markdown,
          'blocks': [
            {'type': 'markdown', 'text': markdown},
          ],
        },
        cancel: cancel,
      ),
      mayDuplicate: true,
      cancel: cancel,
    );
    return reply.json.str('message_ts') ?? 'response';
  }

  /// Replaces the content of a message. False when that is not possible, as with
  /// a message that is gone or whose time for changes is over.
  Future<bool> update(
    String channel,
    String ts, {
    String? markdown,
    String? text,
    List<JsonMap>? blocks,
    required CancelToken cancel,
  }) async {
    try {
      await run(
        () => _api.call(
          'chat.update',
          arguments: {
            'channel': channel,
            'ts': ts,
            'markdown_text': markdown,
            'text': text,
            'blocks': blocks,
          },
          cancel: cancel,
        ),
        cancel: cancel,
      );
      return true;
    } on SlackWriteFailed catch (failure) {
      if (failure.outcome is SendRefused) return false;
      rethrow;
    }
  }

  Future<void> delete(
    String channel,
    String ts, {
    required CancelToken cancel,
  }) async {
    try {
      await run(
        () => _api.call(
          'chat.delete',
          arguments: {'channel': channel, 'ts': ts},
          cancel: cancel,
        ),
        cancel: cancel,
      );
    } on SlackWriteFailed catch (failure) {
      if (failure.code != 'message_not_found') rethrow;
    }
  }

  Future<void> react(
    String channel,
    String ts,
    String name, {
    required CancelToken cancel,
  }) => run(
    () => _api.call(
      'reactions.add',
      arguments: {'channel': channel, 'timestamp': ts, 'name': name},
      maxWait: Duration.zero,
      cancel: cancel,
    ),
    cancel: cancel,
  );

  /// Takes a reaction of the bot away. One that is not there is gone already.
  Future<void> unreact(
    String channel,
    String ts,
    String name, {
    required CancelToken cancel,
  }) async {
    try {
      await run(
        () => _api.call(
          'reactions.remove',
          arguments: {'channel': channel, 'timestamp': ts, 'name': name},
          cancel: cancel,
        ),
        cancel: cancel,
      );
    } on SlackWriteFailed catch (failure) {
      if (failure.code != 'no_reaction') rethrow;
    }
  }

  /// Deletes a file that the bot sent, wherever it stands.
  Future<void> deleteFile(String id, {required CancelToken cancel}) async {
    try {
      await run(
        () =>
            _api.call('files.delete', arguments: {'file': id}, cancel: cancel),
        cancel: cancel,
      );
    } on SlackWriteFailed catch (failure) {
      if (failure.code != 'file_not_found' && failure.code != 'file_deleted') {
        rethrow;
      }
    }
  }

  /// Runs a request and turns its failures into outcomes.
  ///
  /// Slack has no idempotency key, so a request that [mayDuplicate] and whose
  /// answer is lost is uncertain. Every other one can be repeated.
  Future<T> run<T>(
    Future<T> Function() request, {
    bool mayDuplicate = false,
    required CancelToken cancel,
  }) async {
    final lost = mayDuplicate ? SendUncertain.new : SendDeferred.new;
    if (cancel.isCancelled) {
      throw _failed(SendTrouble.interrupted, SendDeferred.new);
    }
    try {
      return await request();
    } on CancelledException {
      throw _failed(SendTrouble.interrupted, lost);
    } on ServiceUnreachable catch (error) {
      throw error.mayHaveArrived
          ? _failed(SendTrouble.unconfirmed, lost, log: error.reason)
          : _failed(
              SendTrouble.unreachable,
              SendDeferred.new,
              log: error.reason,
            );
    } on SlackError catch (error) {
      throw SlackWriteFailed(
        error.message,
        _outcome(error, mayDuplicate: mayDuplicate),
        code: error.code,
      );
    }
  }

  SlackWriteFailed _failed(
    SendTrouble trouble,
    SendOutcome Function(String reason) outcome, {
    String log = '',
  }) => SlackWriteFailed(
    // The log is in English.
    [trouble.name, if (log.isNotEmpty) log].join(': '),
    outcome(trouble.words(_phrases())),
  );

  SendOutcome _outcome(SlackError error, {required bool mayDuplicate}) {
    final reason = error.trouble.words(_phrases(), details: error.code);
    if (error.isRateLimited) {
      return SendDeferred(reason, retryAfter: error.retryAfter);
    }
    if (error.mayHaveArrived) {
      return mayDuplicate ? SendUncertain(reason) : SendDeferred(reason);
    }
    // Once the owner fixes a token or a permission, the message can go.
    final canRetry = error.needsOwner || _passingErrors.contains(error.code);
    return canRetry ? SendDeferred(reason) : SendRefused(reason);
  }

  Future<void> _respond(
    Uri url,
    String text,
    List<JsonMap>? blocks,
    CancelToken cancel,
  ) => run(
    () async {
      final reply = await _http.send(
        'POST',
        url,
        json: {
          'text': text,
          'blocks':
              blocks ??
              [
                {'type': 'markdown', 'text': text},
              ],
        },
        cancel: cancel,
      );
      if (!reply.isOk) {
        throw SlackError('http_${reply.status}', status: reply.status);
      }
    },
    mayDuplicate: true,
    cancel: cancel,
  );
}
