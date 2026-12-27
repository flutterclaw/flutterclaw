import 'dart:convert';
import 'dart:typed_data';

/// The bytes a client sent as base64, with or without `data:…;base64,` in front
/// and with white space anywhere. Null when it is something else, empty, or
/// larger than [maxBytes].
({Uint8List bytes, String? mimeType})? decodeUpload(
  String raw, {
  required int maxBytes,
}) {
  var text = raw.trim();
  String? mimeType;
  if (text.startsWith('data:')) {
    final comma = text.indexOf(',');
    if (comma < 0) return null;
    final header = text.substring(5, comma).split(';');
    if (header.last != 'base64') return null;
    mimeType = header.first.isEmpty ? null : header.first.toLowerCase();
    text = text.substring(comma + 1);
  }
  text = text.replaceAll(RegExp(r'\s+'), '');
  // Before it is decoded, so that a phone never holds both.
  if (text.isEmpty || text.length > 4 * ((maxBytes + 2) ~/ 3)) return null;
  try {
    final bytes = base64Decode(text);
    return bytes.isEmpty || bytes.length > maxBytes
        ? null
        : (bytes: bytes, mimeType: mimeType);
  } on FormatException {
    return null;
  }
}

/// The type of a picture by its first bytes, whatever its name says. Null for
/// anything no provider reads.
String? imageTypeOf(Uint8List bytes) {
  bool startsWith(List<int> magic, [int at = 0]) {
    if (bytes.length < at + magic.length) return false;
    for (var i = 0; i < magic.length; i++) {
      if (bytes[at + i] != magic[i]) return false;
    }
    return true;
  }

  if (startsWith(const [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])) {
    return 'image/png';
  }
  if (startsWith(const [0xff, 0xd8, 0xff])) return 'image/jpeg';
  if (startsWith(ascii.encode('GIF87a')) ||
      startsWith(ascii.encode('GIF89a'))) {
    return 'image/gif';
  }
  if (startsWith(ascii.encode('RIFF')) && startsWith(ascii.encode('WEBP'), 8)) {
    return 'image/webp';
  }
  return null;
}

/// The ending clients expect a picture of [mimeType] to have.
String imageEnding(String mimeType) => switch (mimeType) {
  'image/jpeg' => 'jpg',
  _ => mimeType.substring('image/'.length),
};

/// Sound and video that providers and players know, by file ending.
const Map<String, String> clipTypes = {
  'mp3': 'audio/mpeg',
  'wav': 'audio/wav',
  'm4a': 'audio/mp4',
  'aac': 'audio/aac',
  'ogg': 'audio/ogg',
  'oga': 'audio/ogg',
  'opus': 'audio/opus',
  'flac': 'audio/flac',
  'weba': 'audio/webm',
  'aiff': 'audio/aiff',
  'aif': 'audio/aiff',
  'amr': 'audio/amr',
  'mp4': 'video/mp4',
  'm4v': 'video/mp4',
  'mov': 'video/quicktime',
  'mkv': 'video/x-matroska',
  'avi': 'video/x-msvideo',
  'mpeg': 'video/mpeg',
  'mpg': 'video/mpeg',
  '3gp': 'video/3gpp',
  'wmv': 'video/x-ms-wmv',
  'flv': 'video/x-flv',
  'webm': 'video/webm',
};

/// The part of [name] after the last dot, in lower case and without it.
String endingOf(String name) {
  final dot = name.lastIndexOf('.');
  return dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
}
