import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../../api/chat.dart';
import '../../api/files.dart';
import '../line.dart';

/// A text with the files that go with it, as the machine wants them.
typedef PromptParts = ({String text, List<HermesAttachment> attachments});

/// Brings files to a Hermes server.
///
/// Pictures, sounds and videos are named beside the text of a message. Every
/// other file is named in the text, by a reference that the server hands out.
final class FileUploads {
  FileUploads(this._line);

  final HermesLine _line;

  /// The greeting of the connection on which the server knows that every
  /// message names its files.
  HermesReady? _told;

  /// Returns what [partsOf] needs.
  Future<JsonMap> upload(
    ChatRef chat,
    ChatFile file, {
    void Function(double progress)? onProgress,
    CancelToken? cancel,
  }) async {
    final isMedia = _isMedia(file);
    HermesAttachment stored;
    try {
      stored = await _overHttp(chat, file, onProgress, cancel);
      if (!isMedia) {
        stored = await _line.gateway.prompts.attachUploaded(
          chat.chatId,
          stored,
        );
      }
    } on HermesUnsupported {
      stored = await _overSocket(chat, file);
    }
    return isMedia
        ? {'path': stored.path, 'mime': stored.mimeType}
        : {'reference': stored.referenceText ?? '@file:`${stored.path}`'};
  }

  static bool _isMedia(ChatFile file) => const {
    'image',
    'audio',
    'video',
  }.contains(file.mimeType.split('/').first);

  Future<HermesAttachment> _overHttp(
    ChatRef chat,
    ChatFile file,
    void Function(double progress)? onProgress,
    CancelToken? cancel,
  ) {
    final length = file.size ?? 0;
    var sent = 0;
    final files = _line.api.files;
    final upload = switch (file.mimeType.split('/').first) {
      'image' => files.uploadImage,
      'audio' || 'video' => files.uploadMedia,
      _ => files.uploadFile,
    };
    return upload(
      filename: file.name,
      content: file.open().map((piece) {
        sent += piece.length;
        if (length > 0) onProgress?.call(sent / length);
        return piece;
      }),
      length: length,
      mimeType: file.mimeType,
      profile: chat.agentId,
      cancel: cancel,
    );
  }

  /// For servers without an address for uploads, such as the one on a phone.
  Future<HermesAttachment> _overSocket(ChatRef chat, ChatFile file) async {
    await _nameFiles();
    final bytes = BytesBuilder(copy: false);
    await file.open().forEach(bytes.add);
    final prompts = _line.gateway.prompts;
    final (id, content) = (chat.chatId, bytes.takeBytes());
    return switch (file.mimeType.split('/').first) {
      'image' => prompts.attachImage(id, content, filename: file.name),
      'audio' || 'video' => prompts.attachMedia(
        id,
        content,
        filename: file.name,
        mimeType: file.mimeType,
      ),
      _ => prompts.attachFile(
        id,
        content,
        filename: file.name,
        mimeType: file.mimeType,
      ),
    };
  }

  /// Without this the server gives files that were uploaded for a message that
  /// was not sent to the next one.
  Future<void> _nameFiles() async {
    final connection = _line.connection;
    final ready = connection.ready;
    if (!connection.isCanonical || identical(_told, ready)) return;
    await connection.call('runtime.describe');
    _told = ready;
  }

  /// [text] and the files that [receipts] of [upload] stand for.
  static PromptParts partsOf(String text, List<JsonMap> receipts) {
    final references = [
      for (final receipt in receipts) ?receipt.text('reference'),
    ];
    return (
      text: [
        if (references.isNotEmpty) references.join('\n'),
        if (text.trim().isNotEmpty) text,
      ].join('\n\n'),
      attachments: [
        for (final receipt in receipts)
          if (receipt.text('path') case final path?)
            HermesAttachment(
              path: path,
              mimeType: receipt.text('mime') ?? 'application/octet-stream',
            ),
      ],
    );
  }
}
