import 'dart:io';
import 'dart:typed_data';

import 'package:fc_whatsapp/fc_whatsapp.dart';

import '../shared/send_trouble.dart';

/// A file is encrypted in memory, so this is about what a phone can spare.
const int maxWhatsAppUpload = 64 << 20;

/// What the app of the other side shows in the chat. Larger ones go as a file.
const int _maxPictureBytes = 16 << 20;

/// Reads the file at [path] and decides how the other side should see it, or
/// returns why it cannot be sent.
Future<(WaUpload?, SendTrouble?)> readWhatsAppUpload(
  String path, {
  required String mimeType,
  String? name,
}) async {
  final Uint8List bytes;
  try {
    final file = File(path);
    if (await file.length() > maxWhatsAppUpload) {
      return (null, SendTrouble.tooLarge);
    }
    bytes = await file.readAsBytes();
  } on FileSystemException {
    return (null, SendTrouble.fileGone);
  }
  if (bytes.isEmpty) return (null, SendTrouble.fileEmpty);
  final type = mimeType.split(';').first.trim().toLowerCase();
  if (bytes.length <= _maxPictureBytes) {
    if (imageSizeOf(bytes) case (final width, final height)?
        when type == 'image/jpeg' || type == 'image/png') {
      return (
        WaUpload(
          kind: WaFileKind.image,
          mimeType: type,
          content: bytes,
          width: width,
          height: height,
        ),
        null,
      );
    }
    if (type == 'audio/ogg' || type == 'audio/opus') {
      if (opusSecondsOf(bytes) case final seconds?) {
        return (
          WaUpload(
            kind: WaFileKind.voice,
            mimeType: 'audio/ogg; codecs=opus',
            content: bytes,
            seconds: seconds,
          ),
          null,
        );
      }
    }
    if (const {'audio/mpeg', 'audio/mp4', 'audio/aac'}.contains(type)) {
      return (
        WaUpload(kind: WaFileKind.audio, mimeType: type, content: bytes),
        null,
      );
    }
  }
  return (
    WaUpload(
      kind: type == 'video/mp4' ? WaFileKind.video : WaFileKind.document,
      mimeType: type.contains('/') ? type : 'application/octet-stream',
      content: bytes,
      name: _safeName(name, type),
    ),
    null,
  );
}

String _safeName(String? name, String type) {
  final plain = (name ?? '')
      .split(RegExp(r'[/\\]'))
      .last
      .replaceAll(RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]'), '')
      .trim();
  if (plain.isNotEmpty && plain != '.' && plain != '..') return plain;
  final end = type.split('/').last.replaceAll(RegExp('[^a-z0-9]'), '');
  return end.isEmpty || end.length > 5 ? 'file' : 'file.$end';
}

/// Width and height of a PNG or a JPEG, or null when it is neither. WhatsApp
/// shows a picture without them as a grey square until it is loaded.
(int, int)? imageSizeOf(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  if (bytes.length >= 24 && data.getUint32(0) == 0x89504e47) {
    return (data.getUint32(16), data.getUint32(20));
  }
  if (bytes.length < 4 || data.getUint16(0) != 0xffd8) return null;
  var at = 2;
  while (at + 9 < bytes.length && bytes[at] == 0xff) {
    final marker = bytes[at + 1];
    if (marker == 0xff) {
      at++;
      continue;
    }
    // The frame header has the size. C4, C8 and CC are other tables.
    final isFrame =
        marker >= 0xc0 &&
        marker <= 0xcf &&
        !const {0xc4, 0xc8, 0xcc}.contains(marker);
    if (isFrame) return (data.getUint16(at + 7), data.getUint16(at + 5));
    final length = data.getUint16(at + 2);
    if (length < 2) return null;
    at += 2 + length;
  }
  return null;
}

/// How long a recording in Ogg Opus is, or null when it is something else.
/// WhatsApp plays nothing else as a voice note.
int? opusSecondsOf(Uint8List bytes) {
  final head = _find(bytes, 'OpusHead', from: 0, to: 512);
  if (head == null || head + 12 > bytes.length) return null;
  final data = ByteData.sublistView(bytes);
  final skipped = data.getUint16(head + 10, Endian.little);
  // The last page says how many samples there were, 48000 each second.
  for (var at = bytes.length - 27; at >= 0; at--) {
    if (bytes[at] != 0x4f || !_startsAt(bytes, at, 'OggS')) continue;
    final low = data.getUint32(at + 6, Endian.little);
    final high = data.getInt32(at + 10, Endian.little);
    if (high < 0) continue;
    final samples = high * 0x100000000 + low - skipped;
    return samples <= 0 ? 1 : (samples / 48000).ceil();
  }
  return null;
}

int? _find(Uint8List bytes, String text, {required int from, required int to}) {
  for (var at = from; at < to && at + text.length <= bytes.length; at++) {
    if (_startsAt(bytes, at, text)) return at;
  }
  return null;
}

bool _startsAt(Uint8List bytes, int at, String text) {
  if (at + text.length > bytes.length) return false;
  for (var i = 0; i < text.length; i++) {
    if (bytes[at + i] != text.codeUnitAt(i)) return false;
  }
  return true;
}
