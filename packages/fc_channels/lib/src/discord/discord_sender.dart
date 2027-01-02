import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../adapter/service_client.dart';
import '../shared/later_part.dart';
import '../shared/markdown.dart';
import '../shared/markdown_split.dart';
import '../shared/send_trouble.dart';
import 'discord_writes.dart';

final _log = Logger('fc.channels.discord');

/// Longest content of one message.
const _messageLimit = 2000;

/// The messages that [text] becomes. Drafts, answers and corrections all go
/// through here, so that they look the same.
List<String> discordParts(String text) =>
    splitMarkdown(withoutTables(text), _messageLimit);

/// Turns an answer into messages: splits the text, attaches the files and
/// reports what became of it.
final class DiscordSender {
  DiscordSender(this._writes, this._phrases);

  static const _maxFiles = 10;
  static const _maxFileBytes = 20 << 20;
  static const _maxRequestBytes = 24 << 20;

  final DiscordWrites _writes;
  final PhrasesNow _phrases;

  Future<SendOutcome> send(
    OutgoingMessage message, {
    String? preview,
    required CancelToken cancel,
  }) async {
    final target = message.target;
    final channel = target.threadId ?? target.chatId;
    final (files, notes) = await _load(message);
    if (message.text.trim().isEmpty && files.isEmpty) {
      return SendRefused(
        notes.isEmpty ? SendTrouble.empty.words(_phrases()) : notes.join('\n'),
      );
    }
    final chunks = discordParts(
      [message.text.trimRight(), ...notes].join('\n\n').trimLeft(),
    );
    final groups = _group(files);
    // Files travel with the last text, unless that takes the place of the
    // preview, which cannot get any.
    final isTogether = chunks.length > (preview == null ? 0 : 1);
    final parts = [
      for (final (index, chunk) in chunks.indexed)
        (
          chunk,
          isTogether && index == chunks.length - 1
              ? groups.firstOrNull ?? const <ServiceFile>[]
              : const <ServiceFile>[],
        ),
      for (final group in groups.skip(isTogether ? 1 : 0)) ('', group),
    ];

    final ids = <String>[];
    var why = '';
    Future<String> deliver(String text, List<ServiceFile> files) async {
      if (ids.isEmpty && preview != null) {
        if (text.isNotEmpty &&
            await _writes.edit(channel, preview, text, cancel: cancel)) {
          return preview;
        }
      } else if (ids.isEmpty) {
        final answered = await _writes.answerCommand(
          channel,
          target.replyTo,
          text,
          files: files,
          cancel: cancel,
        );
        if (answered != null) return answered;
      }
      return _writes.post(
        channel,
        text,
        files: files,
        replyTo: ids.isEmpty ? target.replyTo : null,
        isSilent: message.isSilent,
        cancel: cancel,
      );
    }

    for (final (text, files) in parts) {
      Future<SendOutcome?> attempt() async {
        try {
          ids.add(await deliver(text, files));
          return null;
        } on DiscordWriteFailed catch (failure) {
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
    } on DiscordWriteFailed catch (failure) {
      _log.warning('Could not remove a preview: $failure');
    }
  }

  /// The files that can be sent, and a line for each one that cannot.
  Future<(List<ServiceFile>, List<String>)> _load(
    OutgoingMessage message,
  ) async {
    final files = <ServiceFile>[];
    final notes = <String>[];
    final say = _phrases();
    for (final part in message.media) {
      final name = part.name ?? part.blob.path.split('/').last;
      try {
        final file = File(part.blob.path);
        if (await file.length() > _maxFileBytes) {
          notes.add(say('[{name} is too large for Discord]', {'name': name}));
          continue;
        }
        files.add(
          ServiceFile(
            field: '',
            name: name,
            mimeType: part.mimeType,
            bytes: await file.readAsBytes(),
          ),
        );
      } on FileSystemException {
        notes.add(say('[{name} could not be read]', {'name': name}));
      }
    }
    return (files, notes);
  }

  /// Groups that fit in one request, with the field names Discord expects.
  static List<List<ServiceFile>> _group(List<ServiceFile> files) {
    final groups = <List<ServiceFile>>[];
    var size = 0;
    for (final file in files) {
      if (groups.isEmpty ||
          groups.last.length == _maxFiles ||
          size + file.bytes.length > _maxRequestBytes) {
        groups.add([]);
        size = 0;
      }
      size += file.bytes.length;
      groups.last.add(
        ServiceFile(
          field: 'files[${groups.last.length}]',
          name: file.name,
          mimeType: file.mimeType,
          bytes: file.bytes,
        ),
      );
    }
    return groups;
  }
}
