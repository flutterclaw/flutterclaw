import 'dart:io';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../adapter/service_client.dart';
import '../shared/later_part.dart';
import '../shared/markdown_split.dart';
import '../shared/send_trouble.dart';
import 'slack_api.dart';
import 'slack_text.dart';
import 'slack_writes.dart';

final _log = Logger('fc.channels.slack');

/// Limit of `markdown_text` and of the markdown blocks of one message.
const slackMarkdownLimit = 12000;

/// Turns an answer into messages and uploads its files.
final class SlackSender {
  SlackSender(this._api, this._http, this._writes, this._phrases);

  /// Slack takes more, but a file is held in memory while it is sent.
  static const _maxFileBytes = 100 << 20;

  final SlackApi _api;
  final ServiceClient _http;
  final SlackWrites _writes;
  final PhrasesNow _phrases;

  Future<SendOutcome> send(
    OutgoingMessage message, {
    String? preview,
    required CancelToken cancel,
  }) async {
    final target = message.target;
    final channel = target.chatId;
    final (files, notes) = await _load(message);
    if (message.text.trim().isEmpty && files.isEmpty) {
      return SendRefused(
        notes.isEmpty ? SendTrouble.empty.words(_phrases()) : notes.join('\n'),
      );
    }
    final chunks = splitMarkdown(
      withoutBroadcasts(
        [message.text.trimRight(), ...notes].join('\n\n').trimLeft(),
      ),
      slackMarkdownLimit,
    );
    final ids = <String>[];
    Future<List<String>> deliver(String text) async => [
      if (message.onlyFor case final person? when files.isEmpty)
        await _writes.whisper(
          channel,
          person,
          text,
          threadTs: target.threadId,
          replyTo: target.replyTo,
          cancel: cancel,
        )
      else if (ids.isEmpty &&
          preview != null &&
          await _writes.update(
            channel,
            preview,
            markdown: text,
            cancel: cancel,
          ))
        preview
      else
        await _writes.post(
          channel,
          markdown: text,
          threadTs: target.threadId,
          mayRespond: true,
          replyTo: target.replyTo,
          cancel: cancel,
        ),
    ];

    var why = '';
    for (final part in [
      for (final chunk in chunks) () => deliver(chunk),
      if (files.isNotEmpty)
        () => _upload(files, channel, target.threadId, cancel),
    ]) {
      Future<SendOutcome?> attempt() async {
        try {
          ids.addAll(await part());
          return null;
        } on SlackWriteFailed catch (failure) {
          why = failure.reason;
          return failure.outcome;
        }
      }

      if (ids.isEmpty) {
        final failure = await attempt();
        if (failure != null) return failure;
      } else if (await sendLaterPart(attempt, cancel: cancel) != null) {
        _log.info('A later part was not sent: $why');
        return SendUncertain(SendTrouble.onlyPart.words(_phrases()));
      }
    }
    if (preview != null && ids.firstOrNull != preview) {
      await _discard(channel, preview, cancel);
    }
    return SendSucceeded(ids);
  }

  /// A preview that no part took over. Everything is sent by now, so failing to
  /// remove it changes nothing about the outcome.
  Future<void> _discard(
    String channel,
    String preview,
    CancelToken cancel,
  ) async {
    try {
      await _writes.delete(channel, preview, cancel: cancel);
    } on SlackWriteFailed catch (failure) {
      _log.warning('Could not remove a preview: $failure');
    }
  }

  /// `files.getUploadURLExternal`, the bytes, then one
  /// `files.completeUploadExternal` that shares them all. Nothing is visible
  /// before the last step.
  Future<List<String>> _upload(
    List<({String name, Uint8List bytes})> files,
    String channel,
    String? threadTs,
    CancelToken cancel,
  ) async {
    final uploaded = <JsonMap>[];
    for (final file in files) {
      final id = await _writes.run(() async {
        final slot = await _api.call(
          'files.getUploadURLExternal',
          arguments: {'filename': file.name, 'length': file.bytes.length},
          cancel: cancel,
        );
        final url = Uri.tryParse(slot.json.str('upload_url') ?? '');
        final fileId = slot.json.str('file_id');
        if (url == null || !url.hasScheme || fileId == null) {
          throw const SlackError('no_upload_url');
        }
        final reply = await _http.send(
          'POST',
          url,
          headers: {'content-type': 'application/octet-stream'},
          body: file.bytes,
          timeout: const Duration(minutes: 2),
          cancel: cancel,
        );
        if (!reply.isOk) {
          throw SlackError('http_${reply.status}', status: reply.status);
        }
        return fileId;
      }, cancel: cancel);
      uploaded.add({'id': id, 'title': file.name});
    }
    await _writes.run(
      () => _api.call(
        'files.completeUploadExternal',
        arguments: {
          'files': uploaded,
          'channel_id': channel,
          'thread_ts': threadTs,
        },
        cancel: cancel,
      ),
      mayDuplicate: true,
      cancel: cancel,
    );
    return [for (final file in uploaded) '${file['id']}'];
  }

  Future<(List<({String name, Uint8List bytes})>, List<String>)> _load(
    OutgoingMessage message,
  ) async {
    final files = <({String name, Uint8List bytes})>[];
    final notes = <String>[];
    final say = _phrases();
    for (final part in message.media) {
      final name = part.name ?? part.blob.path.split('/').last;
      try {
        final file = File(part.blob.path);
        if (await file.length() > _maxFileBytes) {
          notes.add(say('[{name} is too large to send]', {'name': name}));
          continue;
        }
        final bytes = await file.readAsBytes();
        if (bytes.isEmpty) {
          notes.add(say('[{name} is empty]', {'name': name}));
        } else {
          files.add((name: name, bytes: bytes));
        }
      } on FileSystemException {
        notes.add(say('[{name} could not be read]', {'name': name}));
      }
    }
    return (files, notes);
  }
}
