/// Types of files by the end of their name, as far as a chat shows them in a way
/// of its own.
const Map<String, String> _types = {
  'png': 'image/png',
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'gif': 'image/gif',
  'webp': 'image/webp',
  'heic': 'image/heic',
  'bmp': 'image/bmp',
  'svg': 'image/svg+xml',
  'avif': 'image/avif',
  'mp4': 'video/mp4',
  'm4v': 'video/mp4',
  'mov': 'video/quicktime',
  'webm': 'video/webm',
  'mkv': 'video/x-matroska',
  'mp3': 'audio/mpeg',
  'm4a': 'audio/mp4',
  'aac': 'audio/aac',
  'wav': 'audio/wav',
  'ogg': 'audio/ogg',
  'opus': 'audio/ogg',
  'flac': 'audio/flac',
  'pdf': 'application/pdf',
  'zip': 'application/zip',
  'json': 'application/json',
  'csv': 'text/csv',
  'md': 'text/markdown',
  'txt': 'text/plain',
  'html': 'text/html',
};

/// The end of [path] after the last slash of either kind.
String fileNameOf(String path) {
  final cut = path.lastIndexOf(RegExp(r'[/\\]'));
  return cut < 0 ? path : path.substring(cut + 1);
}

String? _endingOf(String path) {
  final name = fileNameOf(path);
  final dot = name.lastIndexOf('.');
  return dot < 0 ? null : name.substring(dot + 1).toLowerCase();
}

String mimeTypeOf(String path) =>
    _types[_endingOf(path)] ?? 'application/octet-stream';

/// Whether [path] is a picture, a sound or a video.
bool isMediaPath(String path) {
  final type = _types[_endingOf(path)];
  return type != null &&
      (type.startsWith('image/') ||
          type.startsWith('audio/') ||
          type.startsWith('video/'));
}
