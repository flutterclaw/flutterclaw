import 'dart:typed_data';

import 'package:meta/meta.dart';

import 'message_context.dart';
import 'proto_reader.dart';
import 'proto_writer.dart';

/// The kinds of files, which have the same values under other numbers. A number
/// of 0 means that the kind does not have the value.
enum MediaKind {
  image(
    field: 3,
    url: 1,
    mimeType: 2,
    caption: 3,
    hash: 4,
    size: 5,
    height: 6,
    width: 7,
    key: 8,
    encryptedHash: 9,
    path: 11,
    keyTimestamp: 12,
    viewOnce: 25,
  ),
  document(
    field: 7,
    url: 1,
    mimeType: 2,
    title: 3,
    hash: 4,
    size: 5,
    pages: 6,
    key: 7,
    name: 8,
    encryptedHash: 9,
    path: 10,
    keyTimestamp: 11,
    caption: 20,
  ),
  audio(
    field: 8,
    url: 1,
    mimeType: 2,
    hash: 3,
    size: 4,
    seconds: 5,
    voice: 6,
    key: 7,
    encryptedHash: 8,
    path: 9,
    keyTimestamp: 10,
    thumbnail: 0,
    waveform: 19,
    viewOnce: 21,
    caption: 24,
  ),
  video(
    field: 9,
    url: 1,
    mimeType: 2,
    hash: 3,
    size: 4,
    seconds: 5,
    key: 6,
    caption: 7,
    gif: 8,
    height: 9,
    width: 10,
    encryptedHash: 11,
    path: 13,
    keyTimestamp: 14,
    viewOnce: 20,
  ),
  sticker(
    field: 26,
    url: 1,
    hash: 2,
    encryptedHash: 3,
    key: 4,
    mimeType: 5,
    height: 6,
    width: 7,
    path: 8,
    size: 9,
    keyTimestamp: 10,
    animated: 13,
  );

  const MediaKind({
    required this.field,
    required this.url,
    required this.mimeType,
    required this.hash,
    required this.size,
    required this.key,
    required this.encryptedHash,
    required this.path,
    required this.keyTimestamp,
    this.caption = 0,
    this.title = 0,
    this.name = 0,
    this.pages = 0,
    this.seconds = 0,
    this.voice = 0,
    this.gif = 0,
    this.animated = 0,
    this.height = 0,
    this.width = 0,
    this.waveform = 0,
    this.viewOnce = 0,
    this.thumbnail = 16,
  });

  /// The number in a `Message`.
  final int field;

  final int url;
  final int mimeType;
  final int caption;
  final int title;
  final int name;
  final int hash;
  final int size;
  final int pages;
  final int seconds;
  final int voice;
  final int gif;
  final int animated;
  final int height;
  final int width;
  final int key;
  final int encryptedHash;
  final int path;
  final int keyTimestamp;
  final int thumbnail;
  final int waveform;
  final int viewOnce;

  /// The same for all kinds.
  static const context = 17;
}

/// A file that lies encrypted at the servers, and the key to it. All of it is
/// what the sender says.
@immutable
final class MediaMessage {
  const MediaMessage({
    required this.kind,
    this.url,
    this.mimeType,
    this.caption,
    this.title,
    this.name,
    this.hash,
    this.size,
    this.pages,
    this.seconds,
    this.isVoice,
    this.isGif,
    this.isAnimated,
    this.height,
    this.width,
    this.key,
    this.encryptedHash,
    this.path,
    this.keyTimestamp,
    this.thumbnail,
    this.waveform,
    this.isViewOnce,
    this.context,
  });

  factory MediaMessage.read(MediaKind kind, ProtoReader reader) {
    final numbers = <int, int>{};
    final texts = <int, String>{};
    final bytes = <int, Uint8List>{};
    ContextInfo? context;
    while (reader.moveNext()) {
      final field = reader.field;
      if (field == MediaKind.context) {
        context = ContextInfo.read(reader.message());
      } else if (field == kind.url ||
          field == kind.mimeType ||
          field == kind.caption ||
          field == kind.title ||
          field == kind.name ||
          field == kind.path) {
        texts[field] = reader.text();
      } else if (field == kind.hash ||
          field == kind.key ||
          field == kind.encryptedHash ||
          field == kind.thumbnail ||
          field == kind.waveform) {
        bytes[field] = reader.bytes();
      } else if (field == kind.size ||
          field == kind.pages ||
          field == kind.seconds ||
          field == kind.voice ||
          field == kind.gif ||
          field == kind.animated ||
          field == kind.height ||
          field == kind.width ||
          field == kind.keyTimestamp ||
          field == kind.viewOnce) {
        numbers[field] = reader.integer();
      }
    }
    bool? flag(int field) =>
        numbers[field] == null ? null : numbers[field] != 0;
    return MediaMessage(
      kind: kind,
      url: texts[kind.url],
      mimeType: texts[kind.mimeType],
      caption: texts[kind.caption],
      title: texts[kind.title],
      name: texts[kind.name],
      hash: bytes[kind.hash],
      size: numbers[kind.size],
      pages: numbers[kind.pages],
      seconds: numbers[kind.seconds],
      isVoice: flag(kind.voice),
      isGif: flag(kind.gif),
      isAnimated: flag(kind.animated),
      height: numbers[kind.height],
      width: numbers[kind.width],
      key: bytes[kind.key],
      encryptedHash: bytes[kind.encryptedHash],
      path: texts[kind.path],
      keyTimestamp: numbers[kind.keyTimestamp],
      thumbnail: bytes[kind.thumbnail],
      waveform: bytes[kind.waveform],
      isViewOnce: flag(kind.viewOnce),
      context: context,
    );
  }

  /// The same file with [caption] below it, in answer to what [context] says.
  MediaMessage withText(String? caption, ContextInfo? context) => MediaMessage(
    kind: kind,
    url: url,
    mimeType: mimeType,
    caption: caption,
    title: title,
    name: name,
    hash: hash,
    size: size,
    pages: pages,
    seconds: seconds,
    isVoice: isVoice,
    isGif: isGif,
    isAnimated: isAnimated,
    height: height,
    width: width,
    key: key,
    encryptedHash: encryptedHash,
    path: path,
    keyTimestamp: keyTimestamp,
    thumbnail: thumbnail,
    waveform: waveform,
    isViewOnce: isViewOnce,
    context: context,
  );

  final MediaKind kind;
  final String? url;
  final String? mimeType;
  final String? caption;

  /// Only of a document. The clients show [name].
  final String? title;
  final String? name;

  /// SHA-256 of the content, and of what the servers have.
  final Uint8List? hash;
  final Uint8List? encryptedHash;

  /// In bytes.
  final int? size;
  final int? pages;
  final int? seconds;

  /// Whether a recording was spoken into the chat.
  final bool? isVoice;
  final bool? isGif;
  final bool? isAnimated;
  final int? height;
  final int? width;

  /// 32 bytes, from which the keys of the file are made.
  final Uint8List? key;

  /// Where the file lies on any of the hosts of WhatsApp.
  final String? path;

  /// Seconds since 1970.
  final int? keyTimestamp;

  /// A small JPEG, or a PNG for a sticker.
  final Uint8List? thumbnail;

  /// 64 numbers from 0 to 100, how loud a voice note is.
  final Uint8List? waveform;
  final bool? isViewOnce;
  final ContextInfo? context;

  Uint8List toBytes() {
    final writers = <int, void Function(ProtoWriter, int)>{
      kind.url: (w, field) => w.text(field, url),
      kind.mimeType: (w, field) => w.text(field, mimeType),
      kind.caption: (w, field) => w.text(field, caption),
      kind.title: (w, field) => w.text(field, title),
      kind.name: (w, field) => w.text(field, name),
      kind.hash: (w, field) => w.bytes(field, hash),
      kind.size: (w, field) => w.integer(field, size),
      kind.pages: (w, field) => w.integer(field, pages),
      kind.seconds: (w, field) => w.integer(field, seconds),
      kind.voice: (w, field) => w.boolean(field, isVoice),
      kind.gif: (w, field) => w.boolean(field, isGif),
      kind.animated: (w, field) => w.boolean(field, isAnimated),
      kind.height: (w, field) => w.integer(field, height),
      kind.width: (w, field) => w.integer(field, width),
      kind.key: (w, field) => w.bytes(field, key),
      kind.encryptedHash: (w, field) => w.bytes(field, encryptedHash),
      kind.path: (w, field) => w.text(field, path),
      kind.keyTimestamp: (w, field) => w.integer(field, keyTimestamp),
      kind.thumbnail: (w, field) => w.bytes(field, thumbnail),
      kind.waveform: (w, field) => w.bytes(field, waveform),
      kind.viewOnce: (w, field) => w.boolean(field, isViewOnce),
      MediaKind.context: (w, field) => w.bytes(field, context?.toBytes()),
    }..remove(0);
    final writer = ProtoWriter();
    for (final field in writers.keys.toList()..sort()) {
      writers[field]!(writer, field);
    }
    return writer.toBytes();
  }
}
