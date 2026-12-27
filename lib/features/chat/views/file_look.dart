import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';

/// A file as the components show it. [isWhole] gives a picture in its full
/// size; in the conversation a smaller one saves memory.
FcAttachment attachmentOf(
  Words words,
  ChatFile file, {
  double? progress,
  String? failure,
  bool isWhole = false,
}) {
  final (width, height) = (file.width, file.height);
  final kind = attachmentKindOf(file);
  return FcAttachment(
    id: file.id,
    name: file.name,
    kind: kind,
    image: kind != FcAttachmentKind.image
        ? null
        : isWhole
        ? ChatFileImage(file)
        : ResizeImage(
            ChatFileImage(file),
            width: _previewSize,
            height: _previewSize,
            policy: ResizeImagePolicy.fit,
          ),
    size: width == null || height == null || width <= 0 || height <= 0
        ? null
        : Size(width.toDouble(), height.toDouble()),
    detail: switch (file) {
      PastedText(:final lines) => words.chatPastedLines(lines),
      ChatFile(:final duration?) => words.duration(duration),
      ChatFile(:final size?) => words.bytes(size),
      _ => null,
    },
    progress: progress,
    failure: failure,
  );
}

/// In pixels: as wide as the text of a chat on a phone with a fine screen.
const _previewSize = 1200;

FcAttachmentKind attachmentKindOf(ChatFile file) {
  if (file is PastedText) return FcAttachmentKind.text;
  final type = file.mimeType;
  // An SVG is a program for drawing, which the system does not draw.
  if (type == 'image/svg+xml') return FcAttachmentKind.code;
  if (file.isImage) return FcAttachmentKind.image;
  if (type.startsWith('video/')) return FcAttachmentKind.video;
  if (type.startsWith('audio/')) return FcAttachmentKind.audio;
  final ending = file.name.split('.').last.toLowerCase();
  if (const {'csv', 'tsv', 'xls', 'xlsx', 'ods', 'numbers'}.contains(ending)) {
    return FcAttachmentKind.table;
  }
  if (_codes.contains(ending)) return FcAttachmentKind.code;
  return switch (type) {
    'text/calendar' => FcAttachmentKind.event,
    'text/vcard' || 'text/x-vcard' => FcAttachmentKind.contact,
    'text/plain' => FcAttachmentKind.text,
    _ => FcAttachmentKind.document,
  };
}

const _codes = {
  'c', 'cc', 'cpp', 'cs', 'css', 'dart', 'diff', 'go', 'h', 'html', 'ini', //
  'java', 'js', 'json', 'kt', 'log', 'lua', 'patch', 'php', 'py', 'rb', 'rs',
  'sh', 'sql', 'swift', 'toml', 'ts', 'tsx', 'xml', 'yaml', 'yml',
};

/// The word after the fence for a file of code.
String languageOf(ChatFile file) {
  final ending = file.name.split('.').last.toLowerCase();
  return _codes.contains(ending) ? ending : '';
}

/// In bytes. More than that belongs into another app.
const mostReadable = 512 * 1000;

/// Whether the app can show what is in [file] by itself, as text.
bool isReadable(ChatFile file) {
  return (file.size ?? 0) <= mostReadable &&
      (file is PastedText ||
          file.mimeType.startsWith('text/') ||
          file.mimeType == 'application/json' ||
          attachmentKindOf(file) == FcAttachmentKind.code);
}

/// A long text that was pasted. It goes with the message as a file, so that the
/// message stays readable.
final class PastedText extends ChatFile {
  PastedText({required super.id, required super.name, required String text})
    : _bytes = utf8Of(text),
      lines = '\n'.allMatches(text.trimRight()).length + 1,
      super(mimeType: 'text/plain', size: utf8Of(text).length);

  final Uint8List _bytes;
  final int lines;

  @override
  Stream<List<int>> open() => Stream.value(_bytes);
}

Uint8List utf8Of(String text) => Uint8List.fromList(utf8.encode(text));

/// Something another program has handed over, such as a picture of the keyboard.
final class GivenFile extends ChatFile {
  // ignore: prefer_const_constructors_in_immutables, bytes are never constant
  GivenFile({
    required super.id,
    required super.name,
    required super.mimeType,
    required this._bytes,
  }) : super(size: _bytes.length);

  final Uint8List _bytes;

  @override
  Stream<List<int>> open() => Stream.value(_bytes);
}

/// The picture in a [ChatFile], loaded when it is about to be seen.
@immutable
final class ChatFileImage extends ImageProvider<ChatFileImage> {
  const ChatFileImage(this.file);

  final ChatFile file;

  @override
  Future<ChatFileImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    ChatFileImage key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(
    codec: _load(decode),
    scale: 1,
    debugLabel: 'a file of a chat',
  );

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    try {
      final bytes = BytesBuilder(copy: false);
      await for (final piece in file.open()) {
        bytes.add(piece);
      }
      final whole = bytes.takeBytes();
      if (whole.isEmpty) {
        throw const Trouble(TroubleKind.broken, detail: 'An empty picture');
      }
      return await decode(await ui.ImmutableBuffer.fromUint8List(whole));
    } on Object {
      // Or it would never be tried again.
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(this));
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is ChatFileImage && other.file.id == file.id;

  @override
  int get hashCode => file.id.hashCode;
}
