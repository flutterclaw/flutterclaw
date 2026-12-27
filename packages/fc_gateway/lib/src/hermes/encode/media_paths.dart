import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

/// Files of messages as clients see them.
///
/// Hermes hands out paths of its machine and gets them back when a client sends
/// or downloads the file. Those of the phone never leave it, so clients see
/// `/media/<reference>/<name>` instead.
abstract final class MediaPaths {
  static const String root = '/media';

  static final RegExp _path = RegExp(
    r'^/media/([0-9a-f]{32}|[0-9a-f]{64})/([^/]+)$',
  );

  static String ofAttachment(Attachment attachment) =>
      '$root/${attachment.id}/${_safe(attachment.name)}';

  static String ofPart(MediaPart part) =>
      '$root/${part.blob.sha256}/${_safe(part.name ?? _nameOf(part))}';

  /// The file behind a path that [ofAttachment] or [ofPart] made. Null for any
  /// other path. The bytes come from [MediaService.open], which refuses a file
  /// that is gone.
  static StoredFile? find(MediaService media, String path) {
    final match = _path.firstMatch(path);
    if (match == null) return null;
    final reference = match[1]!;
    final name = match[2]!;
    if (reference.length == 64) {
      return StoredFile(
        name: name,
        blob: BlobRef(path: '', sha256: reference, bytes: 0),
      );
    }
    final attachment = media.attachment(reference);
    return attachment == null
        ? null
        : StoredFile(name: name, blob: attachment.blob, attachment: attachment);
  }

  /// The line that stands for a file in the text of a message.
  static String reference(String path, {required bool isImage}) =>
      '${isImage ? '@image:' : '@file:'}${_quoted(path)}';

  static String _safe(String name) {
    final clean = name.replaceAll(
      RegExp(
        r'[/\\\x00-\x1f`"'
        "'"
        r']',
      ),
      '_',
    );
    return clean.isEmpty ? 'file' : clean;
  }

  static String _nameOf(MediaPart part) {
    final kind = part.mimeType.split('/').last.split(';').first;
    return 'file.${kind == 'jpeg' ? 'jpg' : kind}';
  }

  static String _quoted(String path) =>
      RegExp(r'[\s()\[\]{},;]').hasMatch(path) ? '`$path`' : path;
}

/// A file of the media store that a client named by its path.
final class StoredFile {
  const StoredFile({required this.name, required this.blob, this.attachment});

  final String name;

  /// Its size is 0 when only [attachment] knew it and that is null.
  final BlobRef blob;
  final Attachment? attachment;
}
