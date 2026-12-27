import 'package:path/path.dart' as p;

const Map<String, String> _types = {
  'png': 'image/png',
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'gif': 'image/gif',
  'webp': 'image/webp',
  'heic': 'image/heic',
  'heif': 'image/heif',
  'bmp': 'image/bmp',
  'svg': 'image/svg+xml',
  'avif': 'image/avif',
  'mp4': 'video/mp4',
  'm4v': 'video/mp4',
  '3gp': 'video/3gpp',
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
  'gz': 'application/gzip',
  'json': 'application/json',
  'xml': 'application/xml',
  'epub': 'application/epub+zip',
  'rtf': 'application/rtf',
  'doc': 'application/msword',
  'docx':
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'xls': 'application/vnd.ms-excel',
  'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'ppt': 'application/vnd.ms-powerpoint',
  'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  'csv': 'text/csv',
  'md': 'text/markdown',
  'txt': 'text/plain',
  'log': 'text/plain',
  'html': 'text/html',
  'ics': 'text/calendar',
  'vcf': 'text/vcard',
};

/// By the end of the name. The pickers often do not say it.
String mimeTypeOf(String name) =>
    _types[p.extension(name).replaceFirst('.', '').toLowerCase()] ??
    'application/octet-stream';
