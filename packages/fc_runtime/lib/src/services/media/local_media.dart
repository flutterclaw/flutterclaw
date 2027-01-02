import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:path/path.dart' as p;

import '../../api/prompt.dart';
import '../../api/runtime.dart';
import '../../kernel/kernel.dart';
import '../../kernel/refuse.dart';
import '../files/damaged_copies.dart';
import 'mime_sniffer.dart';

/// Files of conversations, stored once under their SHA-256 below `media/`.
final class LocalMedia implements MediaService {
  const LocalMedia(this._kernel);

  static const int maxBytes = 100 * 1024 * 1024;

  /// How long a file is kept that nothing refers to.
  static const Duration _keepUnused = Duration(days: 30);
  static const int _headLength = 512;

  final Kernel _kernel;

  String get _root => p.join(_kernel.home, 'media');
  String _pathOf(String sha256) =>
      p.join(_root, sha256.substring(0, 2), sha256);

  /// Never holds more than one chunk of [bytes] in memory. The size limit
  /// applies while reading: what the sender says about the length is not known
  /// here and would not be trusted.
  @override
  Future<Attachment> import(
    Stream<List<int>> bytes, {
    required String name,
    required String mimeType,
  }) async {
    final incoming = Directory(p.join(_root, '.incoming'));
    await incoming.create(recursive: true);
    final temporary = File(p.join(incoming.path, randomHex(8)));
    final digest = _DigestSink();
    final hash = sha256.startChunkedConversion(digest);
    final head = BytesBuilder();
    var size = 0;
    try {
      final file = await temporary.open(mode: FileMode.writeOnly);
      try {
        await for (final chunk in bytes) {
          size += chunk.length;
          if (size > maxBytes) {
            throw invalid(
              'file',
              'The file is larger than ${maxBytes >> 20} MB.',
            );
          }
          if (head.length < _headLength) {
            head.add(chunk.sublist(0, min(chunk.length, _headLength)));
          }
          hash.add(chunk);
          await file.writeFrom(chunk);
        }
        if (size == 0) throw invalid('file', 'The file is empty.');
        await file.flush();
      } finally {
        await file.close();
      }
      hash.close();
      final sha = digest.value.toString();
      final cleanName = safeFileName(name);
      final attachment = Attachment(
        id: newUuidHex(),
        name: cleanName,
        mimeType: sniffMimeType(
          head.takeBytes(),
          declared: mimeType,
          name: cleanName,
        ),
        blob: BlobRef(path: _pathOf(sha), sha256: sha, bytes: size),
      );
      // From here on without a pause, so that the housekeeping cannot delete
      // the file between the two steps.
      final target = File(attachment.blob.path);
      if (!target.existsSync() || target.lengthSync() != size) {
        target.parent.createSync(recursive: true);
        temporary.renameSync(target.path);
      }
      _kernel.store.attachments.add(attachment, now: _kernel.now);
      return attachment;
    } on FileSystemException catch (error) {
      throw storageRefusal(error, 'The file could not be stored.');
    } finally {
      if (temporary.existsSync()) temporary.deleteSync();
    }
  }

  @override
  Attachment? attachment(String id) => _kernel.store.attachments.find(id);

  @override
  Stream<List<int>> open(BlobRef blob) {
    // The path is derived again: a reference may come from a client.
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(blob.sha256)) {
      throw invalid('sha256', 'Not a reference to a stored file.');
    }
    final file = File(_pathOf(blob.sha256));
    if (!file.existsSync()) {
      throw notFound('file', 'The file is no longer on this phone.');
    }
    return file.openRead();
  }

  /// Deletes files that no message, waiting prompt or unsent delivery needs
  /// and that were not imported in the last 30 days, and leftovers of
  /// interrupted imports. Returns how many bytes became free. Called by the
  /// housekeeping.
  ///
  /// While a damaged database lies aside, nobody knows which of the files from
  /// before its chats need. They stay until the user deletes it.
  int removeUnused() {
    final root = Directory(_root);
    if (!root.existsSync()) return 0;
    final needed = _kernel.store.attachments.referencedHashes;
    final now = _kernel.now;
    final lost = _endOfLostChats();
    var freed = 0;
    for (final directory in root.listSync(followLinks: false)) {
      if (directory is! Directory) continue;
      final isIncoming = p.basename(directory.path) == '.incoming';
      for (final file in directory.listSync(followLinks: false)) {
        if (file is! File) continue;
        final stat = file.statSync();
        final hash = p.basename(file.path);
        final used =
            _kernel.store.attachments.lastImportOf(hash) ?? stat.modified;
        final isOld = isIncoming
            ? now.difference(stat.modified) > const Duration(days: 1)
            : !needed.contains(hash) &&
                  now.difference(used) > _keepUnused &&
                  // Not when it was used: a later import of the same content
                  // does not say that the lost chats can do without it.
                  (lost == null || stat.modified.isAfter(lost));
        if (!isOld) continue;
        file.deleteSync();
        _kernel.store.attachments.forget(hash);
        freed += stat.size;
      }
    }
    return freed;
  }

  /// Chats that lie aside in a damaged database have no files that were stored
  /// later than this. Where a backup has brought them, everything was written
  /// after the time in its name, and the database last.
  DateTime? _endOfLostChats() {
    final damaged = latestDamagedCopy(_kernel.home);
    if (damaged == null) return null;
    final written = File(damaged.path).lastModifiedSync();
    return written.isAfter(damaged.at) ? written : damaged.at;
  }
}

/// [name] without directories and characters that file systems or readers
/// stumble over.
String safeFileName(String name) {
  final base = name.split(RegExp(r'[/\\]')).last;
  final clean = base
      .replaceAll(
        RegExp(
          '[\u0000-\u001f\u007f:*?"<>|\u200b-\u200f\u202a-\u202e\u2060-\u2069]',
        ),
        '',
      )
      .replaceFirst(RegExp(r'^\.+'), '')
      .trim();
  if (clean.isEmpty) return 'file';
  if (clean.length <= 120) return clean;
  final extension = p.extension(clean);
  return extension.length > 12
      ? String.fromCharCodes(clean.runes.take(120))
      : '${String.fromCharCodes(clean.runes.take(100))}$extension';
}

final class _DigestSink implements Sink<Digest> {
  late final Digest value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}
