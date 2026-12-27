/// The type of a file by its name, for the previews of clients.
String mimeTypeOf(String name) =>
    _types[_extension(name)] ??
    (_languages.containsKey(_extension(name))
        ? 'text/plain'
        : 'application/octet-stream');

/// The language of a text preview.
String languageOf(String name) => _languages[_extension(name)] ?? 'text';

String _extension(String name) {
  final dot = name.lastIndexOf('.');
  return dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
}

const Map<String, String> _types = {
  'png': 'image/png',
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'gif': 'image/gif',
  'webp': 'image/webp',
  'svg': 'image/svg+xml',
  'bmp': 'image/bmp',
  'heic': 'image/heic',
  'pdf': 'application/pdf',
  'html': 'text/html',
  'htm': 'text/html',
  'css': 'text/css',
  'csv': 'text/csv',
  'md': 'text/markdown',
  'txt': 'text/plain',
  'json': 'application/json',
  'xml': 'application/xml',
  'zip': 'application/zip',
  'mp3': 'audio/mpeg',
  'm4a': 'audio/mp4',
  'wav': 'audio/wav',
  'ogg': 'audio/ogg',
  'mp4': 'video/mp4',
  'mov': 'video/quicktime',
  'webm': 'video/webm',
};

const Map<String, String> _languages = {
  'c': 'c',
  'cpp': 'cpp',
  'css': 'css',
  'dart': 'dart',
  'go': 'go',
  'h': 'c',
  'html': 'html',
  'java': 'java',
  'js': 'javascript',
  'json': 'json',
  'jsx': 'jsx',
  'kt': 'kotlin',
  'md': 'markdown',
  'py': 'python',
  'rb': 'ruby',
  'rs': 'rust',
  'sh': 'bash',
  'sql': 'sql',
  'swift': 'swift',
  'toml': 'toml',
  'ts': 'typescript',
  'tsx': 'tsx',
  'txt': 'text',
  'xml': 'xml',
  'yaml': 'yaml',
  'yml': 'yaml',
};
