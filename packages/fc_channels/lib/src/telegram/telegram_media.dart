import 'dart:io';
import 'dart:typed_data';

/// Bots may upload this much.
const maxUploadBytes = 50 << 20;

const _maxPhotoBytes = 10 << 20;

/// A file read into memory, and how Telegram should show it.
final class TelegramUpload {
  TelegramUpload(this.method, this.field, this.name, this.mimeType, this.bytes);

  /// Such as `sendPhoto`.
  final String method;

  /// Name of the form field that holds the file.
  final String field;
  final String name;
  final String mimeType;
  final Uint8List bytes;

  bool get isDocument => method == 'sendDocument';

  TelegramUpload get asDocument =>
      TelegramUpload('sendDocument', 'document', name, mimeType, bytes);
}

/// Reads the file at [path], or returns why it cannot be sent.
Future<(TelegramUpload?, String?)> readUpload(
  String path, {
  required String mimeType,
  String? name,
}) async {
  final Uint8List bytes;
  try {
    final file = File(path);
    if (await file.length() > maxUploadBytes) {
      return (null, 'The file is larger than the 50 MB a bot may send');
    }
    bytes = await file.readAsBytes();
  } on FileSystemException {
    return (null, 'A file to send is no longer on the device');
  }
  if (bytes.isEmpty) return (null, 'A file to send is empty');
  final type = mimeType.toLowerCase();
  final fileName = name ?? 'file.${_extension(type)}';
  final (method, field) = switch (type) {
    'image/jpeg' ||
    'image/png' ||
    'image/webp' when bytes.length <= _maxPhotoBytes => ('sendPhoto', 'photo'),
    'video/mp4' => ('sendVideo', 'video'),
    // Telegram plays only Opus in OGG as a voice note.
    'audio/ogg' || 'audio/opus' when _isOpus(bytes) => ('sendVoice', 'voice'),
    'audio/mpeg' ||
    'audio/mp3' ||
    'audio/mp4' ||
    'audio/m4a' ||
    'audio/x-m4a' when _spoken.hasMatch(fileName) => ('sendVoice', 'voice'),
    'audio/mpeg' ||
    'audio/mp3' ||
    'audio/mp4' ||
    'audio/m4a' ||
    'audio/x-m4a' => ('sendAudio', 'audio'),
    _ => ('sendDocument', 'document'),
  };
  return (TelegramUpload(method, field, fileName, type, bytes), null);
}

/// Names that speech synthesis gives its recordings.
final _spoken = RegExp(r'^(voice|speech|tts)([^a-z]|$)', caseSensitive: false);

bool _isOpus(Uint8List bytes) =>
    String.fromCharCodes(bytes.take(64)).contains('OpusHead');

String _extension(String mimeType) => switch (mimeType) {
  'image/jpeg' => 'jpg',
  'audio/mpeg' => 'mp3',
  'audio/mp4' => 'm4a',
  'text/plain' => 'txt',
  _ => mimeType.split('/').last.replaceAll(RegExp(r'[^a-z0-9]'), ''),
};
