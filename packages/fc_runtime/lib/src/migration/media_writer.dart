import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:path/path.dart' as p;

import '../services/media/local_media.dart';
import '../services/media/mime_sniffer.dart';
import 'legacy_lines.dart';
import 'migration_progress.dart';

/// A file that was part of a message.
final class LegacyMedia {
  const LegacyMedia({
    required this.data,
    required this.mimeType,
    required this.name,
  });

  final Base64Text data;
  final String mimeType;
  final String? name;
}

/// Puts the files of messages below `media/`, each once, under their SHA-256.
final class MediaWriter {
  MediaWriter(String home, this._pace) : _root = p.join(home, 'media');

  /// Characters decoded at a time. Four of them make three bytes, so pieces can
  /// be decoded one by one.
  static const int _piece = 1024 * 1024;
  static final RegExp _blank = RegExp(r'\s');

  final String _root;
  final Pace _pace;
  int _count = 0;

  /// How many different files there are.
  int get count => _count;

  /// Stores [media], or returns null when it is damaged or empty.
  Future<MediaPart?> store(LegacyMedia media) async {
    final temporary = File(p.join(_root, 'incoming'));
    temporary.parent.createSync(recursive: true);
    final digest = _DigestSink();
    final hash = sha256.startChunkedConversion(digest);
    final head = BytesBuilder();
    var size = 0;
    final file = await temporary.open(mode: FileMode.writeOnly);
    try {
      for (var at = 0; at < media.data.length; at += _piece) {
        final end = at + _piece;
        final bytes = _decode(
          media.data.slice(
            at,
            end < media.data.length ? end : media.data.length,
          ),
        );
        if (bytes == null) return null;
        if (head.length < 512) head.add(bytes.take(512).toList());
        size += bytes.length;
        hash.add(bytes);
        await _pace.breathe();
        await file.writeFrom(bytes);
      }
      if (size == 0) return null;
      await file.flush();
    } finally {
      await file.close();
    }
    hash.close();
    final sha = digest.value.toString();
    final target = File(p.join(_root, sha.substring(0, 2), sha));
    if (!target.existsSync()) {
      target.parent.createSync(recursive: true);
      temporary.renameSync(target.path);
      _count++;
    }
    final name = media.name == null ? null : safeFileName(media.name!);
    return MediaPart(
      mimeType: sniffMimeType(
        head.takeBytes(),
        declared: media.mimeType,
        name: name ?? '',
      ),
      name: name,
      blob: BlobRef(path: target.path, sha256: sha, bytes: size),
    );
  }

  /// Removes what [store] left behind.
  void close() {
    final temporary = File(p.join(_root, 'incoming'));
    if (temporary.existsSync()) temporary.deleteSync();
  }

  static Uint8List? _decode(String text) {
    try {
      return base64.decode(base64.normalize(text));
    } on FormatException {
      // Line breaks shift the pieces, so this helps only short texts.
      try {
        return base64.decode(base64.normalize(text.replaceAll(_blank, '')));
      } on FormatException {
        return null;
      }
    }
  }
}

final class _DigestSink implements Sink<Digest> {
  late final Digest value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}
