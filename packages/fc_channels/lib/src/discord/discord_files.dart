import 'package:fc_core/fc_core.dart';

import '../adapter/channel_event.dart';
import '../adapter/service_client.dart';
import 'discord_api.dart';

/// The attachments of messages, whose signed URLs expire after a day or so.
final class DiscordFiles {
  DiscordFiles(this._api, this._http, this._clock);

  final DiscordApi _api;
  final ServiceClient _http;
  final Clock _clock;

  /// [attachment] belongs to the message [messageId] of [channelId].
  IncomingFile file(
    JsonMap attachment, {
    required String channelId,
    required String messageId,
    bool isVoiceNote = false,
  }) {
    final url = attachment.str('url') ?? '';
    final id = attachment.str('id');
    return IncomingFile(
      name: attachment.text('filename') ?? 'file',
      mimeType:
          attachment.text('content_type')?.split(';').first ??
          'application/octet-stream',
      bytes: attachment.integer('size'),
      isVoiceNote: isVoiceNote,
      open: (cancel) => _open(url, channelId, messageId, id, cancel),
    );
  }

  Stream<List<int>> _open(
    String url,
    String channelId,
    String messageId,
    String? attachmentId,
    CancelToken cancel,
  ) async* {
    var address = Uri.tryParse(url) ?? Uri();
    var isFresh = false;
    if (address.host.isEmpty || _hasExpired(address)) {
      address = await _refresh(channelId, messageId, attachmentId, cancel);
      isFresh = true;
    }
    var hasStarted = false;
    try {
      await for (final chunk in _http.download(address, cancel: cancel)) {
        hasStarted = true;
        yield chunk;
      }
      return;
    } on ServiceUnreachable {
      if (hasStarted || isFresh) rethrow;
    }
    address = await _refresh(channelId, messageId, attachmentId, cancel);
    yield* _http.download(address, cancel: cancel);
  }

  /// `ex` is the expiry in hexadecimal Unix seconds.
  bool _hasExpired(Uri url) {
    final expiry = int.tryParse(url.queryParameters['ex'] ?? '', radix: 16);
    if (expiry == null) return false;
    final now = _clock.now().millisecondsSinceEpoch ~/ 1000;
    return expiry <= now + 60;
  }

  /// Reading the message again gives new signatures.
  Future<Uri> _refresh(
    String channelId,
    String messageId,
    String? attachmentId,
    CancelToken cancel,
  ) async {
    final ServiceReply reply;
    try {
      reply = await _api.call('GET', [
        'channels',
        channelId,
        'messages',
        messageId,
      ], cancel: cancel);
    } on DiscordRateLimited catch (error) {
      // Longer than a file is waited for.
      throw ServiceUnreachable('$error', mayHaveArrived: true, isLasting: true);
    }
    final message = reply.json;
    final all = [
      ...message.objects('attachments'),
      for (final snapshot in message.objects('message_snapshots'))
        ...?snapshot.object('message')?.objects('attachments'),
    ];
    for (final attachment in all) {
      final url = attachment.str('url');
      if (attachment.str('id') != attachmentId || url == null) continue;
      if (Uri.tryParse(url) case final fresh? when fresh.host.isNotEmpty) {
        return fresh;
      }
    }
    throw ServiceUnreachable(
      'Discord did not give the file (${reply.status})',
      mayHaveArrived: true,
      isLasting: reply.status < 500,
    );
  }
}
