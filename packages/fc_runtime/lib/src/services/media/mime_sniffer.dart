import 'dart:typed_data';

/// The media type of a file, judging by how it begins. [declared] is what the
/// sender claims and [name] the file name; they decide only where the content
/// does not contradict them.
///
/// The type decides whether a file is shown to a model as an image or opened
/// by a viewer, so a claim is not enough.
String sniffMimeType(
  Uint8List head, {
  required String declared,
  required String name,
}) {
  final found = _bySignature(head);
  final byName = _byExtension[_extensionOf(name)];
  final said = declared.split(';').first.trim().toLowerCase();
  // Nobody knew better, so the name says it.
  final claimed = said.isEmpty || said == _anything ? byName ?? said : said;
  if (found == 'application/zip') {
    // Office documents are ZIP archives; their name tells which one.
    return byName != null && _zipBased.contains(byName) ? byName : found!;
  }
  if (found != null) {
    // Voice notes and videos share their container formats.
    final isSameFormat =
        found == 'video/mp4' && claimed == 'audio/mp4' ||
        found == 'video/webm' && claimed == 'audio/webm' ||
        found == 'audio/ogg' && claimed == 'video/ogg';
    return isSameFormat ? claimed : found;
  }
  // The content has no known signature, so it is not what these claim.
  bool isPossible(String type) =>
      !_signed.contains(type) &&
      // Some systems take the source code of TypeScript for a video.
      !(_isMedia.hasMatch(type) && type != _svg && _isText(head)) &&
      (type.startsWith('text/') || _textTypes.contains(type)
          ? _isText(head)
          : true);
  if (_isMimeType.hasMatch(claimed) &&
      claimed != _anything &&
      isPossible(claimed)) {
    return claimed;
  }
  if (byName != null && isPossible(byName)) return byName;
  return _isText(head) ? 'text/plain' : _anything;
}

String? _bySignature(Uint8List head) {
  bool has(String text, [int at = 0]) {
    if (head.length < at + text.length) return false;
    for (var i = 0; i < text.length; i++) {
      if (head[at + i] != text.codeUnitAt(i)) return false;
    }
    return true;
  }

  if (has('\xFF\xD8\xFF')) return 'image/jpeg';
  if (has('\x89PNG\r\n\x1a\n')) return 'image/png';
  if (has('GIF87a') || has('GIF89a')) return 'image/gif';
  if (has('RIFF') && has('WEBP', 8)) return 'image/webp';
  if (has('RIFF') && has('WAVE', 8)) return 'audio/wav';
  if (has('%PDF-')) return 'application/pdf';
  if (has('PK\x03\x04') || has('PK\x05\x06')) return 'application/zip';
  if (has('OggS')) return 'audio/ogg';
  if (has('fLaC')) return 'audio/flac';
  if (has('ID3')) return 'audio/mpeg';
  if (has('\x1A\x45\xDF\xA3')) return 'video/webm';
  if (has('ftyp', 4)) {
    final brand = String.fromCharCodes(head.take(12).skip(8));
    return switch (brand) {
      'heic' || 'heix' || 'mif1' || 'msf1' => 'image/heic',
      'avif' => 'image/avif',
      'M4A ' || 'M4B ' => 'audio/mp4',
      'qt  ' => 'video/quicktime',
      _ => 'video/mp4',
    };
  }
  if (head.length > 2 && head[0] == 0xFF) {
    // AAC with ADTS headers and MPEG audio start with a sync word.
    if (head[1] & 0xF6 == 0xF0) return 'audio/aac';
    if (head[1] & 0xE0 == 0xE0 && head[1] & 0x06 != 0) return 'audio/mpeg';
  }
  return null;
}

String _extensionOf(String name) {
  final dot = name.lastIndexOf('.');
  return dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
}

bool _isText(Uint8List head) =>
    !head.any((byte) => byte < 0x20 && byte != 9 && byte != 10 && byte != 13);

final RegExp _isMedia = RegExp('^(?:image|audio|video)/');
const String _anything = 'application/octet-stream';
const String _svg = 'image/svg+xml';

final RegExp _isMimeType = RegExp(r'^[a-z]+/[a-z0-9][a-z0-9.+-]*$');

/// Formats that [_bySignature] always recognizes.
const Set<String> _signed = {
  'image/jpeg',
  'image/png',
  'image/gif',
  'image/webp',
  'application/pdf',
  'application/zip',
  ..._zipBased,
};

const Set<String> _zipBased = {
  'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  'application/epub+zip',
  'application/vnd.oasis.opendocument.text',
  'application/vnd.oasis.opendocument.spreadsheet',
};

const Set<String> _textTypes = {'application/json', 'application/xml'};

const Map<String, String> _byExtension = {
  'txt': 'text/plain',
  'md': 'text/markdown',
  'csv': 'text/csv',
  'html': 'text/html',
  'htm': 'text/html',
  'json': 'application/json',
  'xml': 'application/xml',
  'svg': 'image/svg+xml',
  'ics': 'text/calendar',
  'vcf': 'text/vcard',
  'docx':
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  'epub': 'application/epub+zip',
  'odt': 'application/vnd.oasis.opendocument.text',
  'ods': 'application/vnd.oasis.opendocument.spreadsheet',
  'amr': 'audio/amr',
  'mp3': 'audio/mpeg',
  'm4a': 'audio/mp4',
  'aac': 'audio/aac',
  'wav': 'audio/wav',
  'flac': 'audio/flac',
  'ogg': 'audio/ogg',
  'oga': 'audio/ogg',
  'opus': 'audio/ogg',
  'weba': 'audio/webm',
  'mp4': 'video/mp4',
  'm4v': 'video/mp4',
  'mov': 'video/quicktime',
  'webm': 'video/webm',
  '3gp': 'video/3gpp',
  'mkv': 'video/x-matroska',
  'heic': 'image/heic',
};
