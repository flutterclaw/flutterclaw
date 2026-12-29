import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../adapter/service_client.dart';
import '../shared/markdown.dart';
import '../shared/rich_text.dart';
import '../shared/send_trouble.dart';
import '../shared/split.dart';
import '../shared/written_out.dart';
import 'signal_api.dart';
import 'signal_memory.dart';
import 'signal_styles.dart';

final _log = Logger('fc.channels.signal');

/// Signal shows longer messages as an attached text, without styles.
const signalMaxText = 2000;

/// What Signal takes as attachments of one message.
const _maxAttachmentBytes = 95 << 20;

/// Sends through `/v2/send` and `/v1/typing-indicator`.
final class SignalOutbound {
  SignalOutbound({
    required this._api,
    required this._memory,
    required this._clock,
    required this._phrases,
  });

  final SignalApi _api;
  final SignalMemory _memory;
  final Clock _clock;
  final PhrasesNow _phrases;

  Future<SendOutcome> send(
    OutgoingMessage message, {
    required CancelToken cancel,
  }) async {
    _memory.lastActivity = _clock.elapsed();
    final attachments = <String>[];
    var bytes = 0;
    for (final part in message.media) {
      try {
        final file = File(part.blob.path);
        bytes += await file.length();
        if (bytes > _maxAttachmentBytes) {
          return SendRefused(_why(SendTrouble.tooLarge));
        }
        attachments.add(
          _dataUri(part.mimeType, part.name, await file.readAsBytes()),
        );
      } on FileSystemException {
        return SendRefused(_why(SendTrouble.fileGone));
      }
    }
    final parts = splitRichText(
      writtenOut(parseMarkdown(message.text)),
      limit: signalMaxText,
    );
    if (parts.isEmpty) {
      if (attachments.isEmpty) {
        return SendRefused(_why(SendTrouble.empty));
      }
      parts.add(const RichText(''));
    }
    final sent = <String>[];
    for (var i = 0; i < parts.length; i++) {
      final failed = await _sendOne(
        message,
        parts[i],
        attachments: i == 0 ? attachments : const [],
        quote: i == 0,
        sent: sent,
        cancel: cancel,
      );
      if (failed == null) continue;
      // Sending everything again would repeat what already arrived.
      return sent.isEmpty ? failed : SendUncertain(_why(SendTrouble.onlyPart));
    }
    return SendSucceeded(sent);
  }

  /// Shows "typing…", except in a note to self and when the server is not in a
  /// json-rpc mode ([isLive]): there it would wait until a receive is over, and
  /// the answer behind it.
  Future<void> showTyping(
    DeliveryTarget target, {
    required bool isLive,
    required CancelToken cancel,
  }) async {
    _memory.lastActivity = _clock.elapsed();
    if (!isLive) return;
    if (target.chatId == _api.number || target.chatId == _memory.uuid) return;
    try {
      final reply = await _api.request(
        'PUT',
        ['v1', 'typing-indicator', _api.number],
        json: {'recipient': target.chatId},
        timeout: const Duration(seconds: 5),
        cancel: cancel,
      );
      if (!reply.isOk) _log.fine('Typing was not shown: ${reply.status}');
    } on ServiceUnreachable catch (error) {
      _log.fine('Typing was not shown: ${error.reason}');
    }
  }

  /// A message of Signal is named by its time and its author. As with typing,
  /// a server that is not in a json-rpc mode would hold the answer back.
  Future<void> markSeen(
    DeliveryTarget target,
    String messageId, {
    required bool isLive,
    required CancelToken cancel,
  }) async {
    if (!isLive) return;
    final cut = messageId.indexOf(':');
    final timestamp = int.tryParse(cut < 0 ? '' : messageId.substring(0, cut));
    if (timestamp == null) return;
    try {
      final reply = await _api.request(
        'POST',
        ['v1', 'reactions', _api.number],
        json: {
          'recipient': target.chatId,
          'reaction': '\u{1F440}',
          'target_author': messageId.substring(cut + 1),
          'timestamp': timestamp,
        },
        timeout: const Duration(seconds: 5),
        cancel: cancel,
      );
      if (!reply.isOk) _log.fine('The message was not marked: ${reply.status}');
    } on ServiceUnreachable catch (error) {
      _log.fine('The message was not marked: ${error.reason}');
    }
  }

  Future<SendOutcome?> _sendOne(
    OutgoingMessage message,
    RichText part, {
    required List<String> attachments,
    required bool quote,
    required List<String> sent,
    required CancelToken cancel,
  }) async {
    if (cancel.isCancelled) {
      return SendDeferred(_why(SendTrouble.interrupted));
    }
    final ServiceReply reply;
    try {
      reply = await _api.request(
        'POST',
        ['v2', 'send'],
        json: {
          'number': _api.number,
          'recipients': [message.target.chatId],
          'message': signalMarkup(part),
          'text_mode': 'styled',
          if (attachments.isNotEmpty) 'base64_attachments': attachments,
          if (quote) ..._quote(message.target.replyTo),
          // Only affects whether a note to self rings.
          if (message.isSilent) 'notify_self': false,
        },
        // In the normal mode the server waits for a receive to finish first.
        timeout: const Duration(minutes: 3),
        cancel: cancel,
      );
    } on ServiceUnreachable catch (error) {
      return error.mayHaveArrived
          ? SendUncertain(_why(SendTrouble.unconfirmed))
          : SendDeferred(_why(SendTrouble.unreachable));
    } on CancelledException {
      return SendUncertain(_why(SendTrouble.interrupted));
    }
    if (!reply.isOk) return refusal(reply);
    return _record(reply, part, sent, message.target.chatId);
  }

  /// Reads the answer of a successful send, which can still say that nobody got
  /// the message.
  SendOutcome? _record(
    ServiceReply reply,
    RichText part,
    List<String> sent,
    String chat,
  ) {
    final results = resultsOf(reply);
    final timestamp = results.firstOrNull?.integer('timestamp');
    if (timestamp == null) {
      return SendUncertain(_why(SendTrouble.unconfirmed));
    }
    if (undelivered(results, chat) case final failure?) return failure;
    _memory.noteSent(timestamp, part.text);
    sent.add('$timestamp');
    return null;
  }

  /// Why nobody in [chat] got what the server took, or null when somebody did.
  SendOutcome? undelivered(List<JsonMap> results, String chat) {
    final failures = [
      for (final result in results)
        ...?result.object('errors')?.objects('recipients'),
    ];
    if (failures.isEmpty) return null;
    _log.warning('${failures.length} recipients did not get a message');
    // In a group the others did get it.
    return chat.startsWith('group.')
        ? null
        : _recipientFailure(failures.first.str('reason') ?? 'unknown');
  }

  String _why(SendTrouble trouble, [String details = '']) =>
      trouble.words(_phrases(), details: details);

  SendOutcome _recipientFailure(String reason) {
    if (reason.contains('UNREGISTERED')) {
      return SendRefused(_why(SendTrouble.notOnSignal));
    }
    if (reason.contains('IDENTITY')) {
      return SendRefused(_why(SendTrouble.safetyNumberChanged));
    }
    return reason.contains('NETWORK')
        ? SendUncertain(_why(SendTrouble.unconfirmed))
        : SendDeferred(_why(SendTrouble.refused, reason));
  }

  /// Why a request that the server refused did not work.
  SendOutcome refusal(ServiceReply reply) {
    final output = SignalApi.outputOf(reply);
    final said = output.toLowerCase();
    bool says(List<String> words) => words.any(said.contains);
    if (reply.status == 429 || says(const ['rate limit', 'ratelimit'])) {
      return SendDeferred(_why(SendTrouble.mustWait));
    }
    final problem = SignalApi.problemOf(reply.status, output);
    if (reply.status == 401 ||
        reply.status == 403 ||
        reply.status == 404 ||
        // The same words are used for a recipient without Signal.
        problem.needsOwner && output.contains(_api.number)) {
      return SendDeferred(_why(SendTrouble.signInRefused));
    }
    final error = SignalApi.errorOf(output);
    // Errors of the network between signal-cli and Signal come as status 400,
    // with the name of the exception.
    return reply.status >= 500 ||
            says(const ['timeout', 'timed out', 'connection', 'exception']) &&
                !said.contains('attachmentinvalid')
        ? SendUncertain(_why(SendTrouble.unconfirmed, error))
        : SendRefused(_why(SendTrouble.refused, error));
  }

  JsonMap _quote(String? replyTo) {
    final split = replyTo?.indexOf(':') ?? -1;
    if (split < 0) return const {};
    final timestamp = int.tryParse(replyTo!.substring(0, split));
    final author = replyTo.substring(split + 1);
    if (timestamp == null || author.isEmpty) return const {};
    return withoutNulls({
      'quote_timestamp': timestamp,
      'quote_author': author,
      'quote_message': _memory.textOf(timestamp),
    });
  }

  static String _dataUri(String mimeType, String? name, List<int> bytes) {
    final type = RegExp(r'^[\w.+-]+/[\w.+-]+$').hasMatch(mimeType)
        ? mimeType
        : 'application/octet-stream';
    // The server refuses slashes, and quotes would end the parameter.
    final safe = (name ?? '').replaceAll(RegExp(r'[\x00-\x1f"/\\;]'), '_');
    final filename = safe.isEmpty || safe == '.' || safe == '..'
        ? ''
        : ';filename="$safe"';
    return 'data:$type$filename;base64,${base64.encode(bytes)}';
  }
}

/// What the server says about each message it took.
List<JsonMap> resultsOf(ServiceReply reply) {
  try {
    final body = jsonDecode(reply.text) as Object?;
    return [
      for (final item in body is List<Object?> ? body : [body])
        ?asJsonMap(item),
    ];
  } on FormatException {
    return const [];
  }
}
