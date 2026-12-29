import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../adapter/service_client.dart';
import '../shared/later_part.dart';
import '../shared/rich_text.dart';
import '../shared/send_trouble.dart';
import 'telegram_api.dart';
import 'telegram_entities.dart';
import 'telegram_media.dart';
import 'telegram_requests.dart';

const _maxCaption = 1024;

/// Sends answers, one message after the other.
final class TelegramOutbound {
  TelegramOutbound({required this._requests, this._phrases = inEnglish});

  final TelegramRequests _requests;
  final PhrasesNow _phrases;

  Future<SendOutcome> send(
    OutgoingMessage message, {
    String? preview,
    required CancelToken cancel,
  }) async {
    final uploads = <TelegramUpload>[];
    for (final part in message.media) {
      final (upload, reason) = await readUpload(
        part.blob.path,
        mimeType: part.mimeType,
        name: part.name,
      );
      if (upload == null) return SendRefused(reason!.words(_phrases()));
      uploads.add(upload);
    }
    final parts = _requests.split(message.text);
    final edited = preview != null && preview.startsWith('m:')
        ? int.tryParse(preview.substring(2))
        : null;
    final caption =
        edited == null &&
            uploads.isNotEmpty &&
            parts.length == 1 &&
            parts.single.length <= _maxCaption
        ? parts.single
        : null;
    if (parts.isEmpty && uploads.isEmpty) {
      return SendRefused(SendTrouble.empty.words(_phrases()));
    }

    final delivery = _Delivery(message, cancel, _phrases);
    for (var i = 0; caption == null && i < parts.length; i++) {
      final failed = i == 0 && edited != null
          ? await _finishPreview(delivery, edited, parts[i])
          : await _sendText(delivery, parts[i]);
      if (failed != null) return failed;
    }
    for (var i = 0; i < uploads.length; i++) {
      final failed = await _sendFile(
        delivery,
        uploads[i],
        i == 0 ? caption : null,
      );
      if (failed != null) return failed;
    }
    return SendSucceeded(delivery.sent);
  }

  /// Sends one message of the answer. Returns why the whole send failed, or
  /// null when it went out.
  Future<SendOutcome?> _sendText(_Delivery delivery, RichText part) =>
      delivery.run(() async {
        var params = {
          ..._requests.chat(delivery.target),
          ..._requests.text(part),
          ...delivery.options(_requests.reply(delivery.target)),
        };
        var reply = await _requests.call(
          'sendMessage',
          params,
          delivery.cancel,
        );
        if (refusesEntities(reply)) {
          params = {...params, 'entities': null};
          reply = await _requests.call('sendMessage', params, delivery.cancel);
        }
        return _retryOutsideTopic(reply, 'sendMessage', params, delivery);
      });

  /// Turns the preview message of a group into the first part of the answer.
  Future<SendOutcome?> _finishPreview(
    _Delivery delivery,
    int messageId,
    RichText part,
  ) async {
    var gone = false;
    final failed = await delivery.run(() async {
      final params = {
        'chat_id': _requests.chatId(delivery.target.chatId),
        'message_id': messageId,
        ..._requests.text(part),
      };
      var reply = await _requests.call(
        'editMessageText',
        params,
        delivery.cancel,
      );
      if (refusesEntities(reply)) {
        reply = await _requests.call('editMessageText', {
          ...params,
          'entities': null,
        }, delivery.cancel);
      }
      if (reply is TelegramError) {
        // It already shows the answer.
        if (reply.saysAny(const ['not modified'])) {
          return TelegramOk({'message_id': messageId});
        }
        gone = reply.saysAny(const [
          'message to edit not found',
          "message can't be edited",
          'message_id_invalid',
        ]);
        if (gone) return null;
      }
      return reply;
    }, isRepeatable: true);
    return gone ? _sendText(delivery, part) : failed;
  }

  Future<SendOutcome?> _sendFile(
    _Delivery delivery,
    TelegramUpload upload,
    RichText? caption,
  ) => delivery.run(() async {
    Future<TelegramReply> attempt(TelegramUpload file) async {
      final params = {
        ..._requests.chat(delivery.target),
        if (caption != null) 'caption': caption.text,
        if (caption != null) 'caption_entities': telegramEntities(caption),
        ...delivery.options(_requests.reply(delivery.target)),
      };
      final files = [
        ServiceFile(
          field: file.field,
          name: file.name,
          mimeType: file.mimeType,
          bytes: file.bytes,
        ),
      ];
      final reply = await _requests.call(
        file.method,
        params,
        delivery.cancel,
        files: files,
      );
      return _retryOutsideTopic(
        reply,
        file.method,
        params,
        delivery,
        files: files,
      );
    }

    final reply = await attempt(upload);
    // Odd dimensions of a photo or a user who takes no voice notes: the same
    // bytes still go through as a plain file.
    if (reply is TelegramError && reply.status == 400 && !upload.isDocument) {
      return attempt(upload.asDocument);
    }
    return reply;
  });

  /// A topic of a private chat that was deleted: the same person still gets the
  /// answer. In a group it would appear in front of other people.
  Future<TelegramReply> _retryOutsideTopic(
    TelegramReply reply,
    String method,
    JsonMap params,
    _Delivery delivery, {
    List<ServiceFile>? files,
  }) async {
    final chat = params['chat_id'];
    if (reply is TelegramError &&
        reply.saysAny(const ['thread not found']) &&
        params['message_thread_id'] != null &&
        chat is int &&
        chat > 0) {
      return _requests.call(
        method,
        {...params, 'message_thread_id': null},
        delivery.cancel,
        files: files,
      );
    }
    return reply;
  }
}

/// One [TelegramOutbound.send] in progress.
final class _Delivery {
  _Delivery(this.message, this.cancel, this._phrases);

  final OutgoingMessage message;
  final CancelToken cancel;
  final PhrasesNow _phrases;
  final List<String> sent = [];

  DeliveryTarget get target => message.target;

  /// Parameters of a new message. Only the first one quotes.
  JsonMap options(JsonMap reply) => {
    if (message.isSilent) 'disable_notification': true,
    if (sent.isEmpty) ...reply,
  };

  /// Performs one request and records its message. A null reply means that the
  /// caller will send it in another way.
  ///
  /// When the answer to it is lost, a request that [isRepeatable] can be made
  /// again, while every other one could send the same thing twice.
  Future<SendOutcome?> run(
    Future<TelegramReply?> Function() request, {
    bool isRepeatable = false,
  }) async {
    final lost = isRepeatable ? SendDeferred.new : SendUncertain.new;
    if (sent.isEmpty) return _attempt(request, lost);
    final failure = await sendLaterPart(
      () => _attempt(request, lost),
      cancel: cancel,
    );
    return failure == null ? null : SendUncertain(_why(SendTrouble.onlyPart));
  }

  Future<SendOutcome?> _attempt(
    Future<TelegramReply?> Function() request,
    SendOutcome Function(String reason) lost,
  ) async {
    if (cancel.isCancelled) return SendDeferred(_why(SendTrouble.interrupted));
    try {
      switch (await request()) {
        case null:
          return null;
        case final TelegramOk reply:
          sent.add('${reply.object.integer('message_id')}');
          return null;
        case final TelegramError error:
          return outcomeOfError(error, _phrases(), lost: lost);
      }
    } on ServiceUnreachable catch (error) {
      return error.mayHaveArrived
          ? lost(_why(SendTrouble.unconfirmed))
          : SendDeferred(_why(SendTrouble.unreachable));
    } on CancelledException {
      return lost(_why(SendTrouble.interrupted));
    }
  }

  String _why(SendTrouble trouble) => trouble.words(_phrases());
}

/// Whether Telegram does not take the marks of a text, which can go out without
/// them.
bool refusesEntities(TelegramReply reply) =>
    reply is TelegramError &&
    reply.status == 400 &&
    reply.saysAny(const ['entit']);

/// What an [error] means for the message it is about. [lost] is the outcome when
/// nobody knows whether Telegram has done it.
SendOutcome outcomeOfError(
  TelegramError error,
  Phrases say, {
  required SendOutcome Function(String reason) lost,
}) {
  final why = error.description;
  return switch (error.status) {
    _ when error.status == 429 || error.retryAfter != null => SendDeferred(
      SendTrouble.mustWait.words(say),
      retryAfter: error.retryAfter,
    ),
    401 || 404 => SendDeferred(SendTrouble.signInRefused.words(say)),
    409 => SendDeferred(SendTrouble.refused.words(say, details: why)),
    >= 500 => lost(SendTrouble.unconfirmed.words(say, details: why)),
    _ => SendRefused(SendTrouble.refused.words(say, details: why)),
  };
}
