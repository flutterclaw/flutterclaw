/// Reading and cleaning picture files: the size they show, when they were taken,
/// and what has to go before they leave the phone, above all where.
library;

import 'dart:typed_data';

/// A picture without its metadata.
final class CleanPicture {
  const CleanPicture({
    required this.bytes,
    required this.mimeType,
    required this.extension,
    this.width,
    this.height,
    this.takenAt,
  });

  final Uint8List bytes;
  final String mimeType;
  final String extension;

  /// As shown, after turning it the way it says.
  final int? width;
  final int? height;

  /// Local time of the camera.
  final DateTime? takenAt;
}

/// The media type of a picture and the ending of its file, by how it begins.
(String, String)? pictureFormat(Uint8List bytes) {
  bool has(String text, int at) => _startsWith(bytes, text.codeUnits, at);
  if (_startsWith(bytes, const [0xff, 0xd8])) return ('image/jpeg', 'jpg');
  if (has('\x89PNG', 0)) return ('image/png', 'png');
  if (has('GIF8', 0)) return ('image/gif', 'gif');
  if (has('RIFF', 0) && has('WEBP', 8)) return ('image/webp', 'webp');
  if (has('ftypavi', 4)) return ('image/avif', 'avif');
  if (has('ftyphe', 4) || has('ftypmif1', 4) || has('ftypmsf1', 4)) {
    return ('image/heic', 'heic');
  }
  // DNG as well, which cameras of phones write as a raw picture.
  if (_startsWith(bytes, const [0x49, 0x49, 0x2a, 0]) ||
      _startsWith(bytes, const [0x4d, 0x4d, 0, 0x2a])) {
    return ('image/tiff', 'tiff');
  }
  return null;
}

/// Null for a format whose metadata cannot be removed here.
CleanPicture? cleanPicture(Uint8List bytes) {
  if (bytes.length > 3 && bytes[0] == 0xff && bytes[1] == 0xd8) {
    return _cleanJpeg(bytes);
  }
  if (bytes.length > 8 && _startsWith(bytes, const [0x89, 0x50, 0x4e, 0x47])) {
    return _cleanPng(bytes);
  }
  // GIF has no place where cameras put a position.
  if (bytes.length > 10 && _startsWith(bytes, const [0x47, 0x49, 0x46, 0x38])) {
    final data = ByteData.sublistView(bytes);
    return CleanPicture(
      bytes: bytes,
      mimeType: 'image/gif',
      extension: 'gif',
      width: data.getUint16(6, Endian.little),
      height: data.getUint16(8, Endian.little),
    );
  }
  return null;
}

bool _startsWith(Uint8List bytes, List<int> start, [int offset = 0]) {
  if (bytes.length < offset + start.length) return false;
  for (var i = 0; i < start.length; i++) {
    if (bytes[offset + i] != start[i]) return false;
  }
  return true;
}

/// Start of frame markers, which carry the size.
bool _isFrame(int marker) =>
    marker >= 0xc0 &&
    marker <= 0xcf &&
    marker != 0xc4 &&
    marker != 0xc8 &&
    marker != 0xcc;

/// Keeps the picture and drops Exif, XMP, IPTC, comments, further pictures and
/// whatever follows the end, where motion photos keep a video. The way up is
/// written back, or portraits would lie on their side.
CleanPicture? _cleanJpeg(Uint8List bytes) {
  final body = BytesBuilder(copy: false);
  var orientation = 1;
  DateTime? takenAt;
  int? width;
  int? height;
  var at = 2;
  var ended = false;
  while (!ended && at + 1 < bytes.length) {
    if (bytes[at] != 0xff) return null;
    final marker = bytes[at + 1];
    if (marker == 0xff) {
      at++;
      continue;
    }
    if (marker == 0xd9) {
      body.add(const [0xff, 0xd9]);
      ended = true;
      break;
    }
    if (at + 3 >= bytes.length) return null;
    final length = bytes[at + 2] << 8 | bytes[at + 3];
    final end = at + 2 + length;
    if (length < 2 || end > bytes.length) return null;
    final isExif =
        marker == 0xe1 &&
        _startsWith(bytes, const [0x45, 0x78, 0x69, 0x66, 0, 0], at + 4);
    if (isExif) {
      final exif = _Exif.read(Uint8List.sublistView(bytes, at + 10, end));
      orientation = exif.orientation ?? orientation;
      takenAt = exif.takenAt ?? takenAt;
    }
    final isMultiPicture =
        marker == 0xe2 &&
        _startsWith(bytes, const [0x4d, 0x50, 0x46, 0], at + 4);
    final isDropped =
        marker == 0xe1 || marker == 0xed || marker == 0xfe || isMultiPicture;
    if (!isDropped) body.add(Uint8List.sublistView(bytes, at, end));
    if (_isFrame(marker) && length >= 7) {
      height = bytes[at + 5] << 8 | bytes[at + 6];
      width = bytes[at + 7] << 8 | bytes[at + 8];
    }
    at = end;
    if (marker == 0xda) {
      // The compressed data runs up to the next marker that is not part of it.
      final start = at;
      while (at + 1 < bytes.length) {
        final next = bytes[at + 1];
        if (bytes[at] == 0xff &&
            next != 0 &&
            next != 0xff &&
            (next < 0xd0 || next > 0xd7)) {
          break;
        }
        at++;
      }
      if (at + 1 >= bytes.length) at = bytes.length;
      body.add(Uint8List.sublistView(bytes, start, at));
    }
  }
  if (width == null) return null;
  final clean = BytesBuilder(copy: false)..add(const [0xff, 0xd8]);
  if (orientation > 1) clean.add(_orientationSegment(orientation));
  clean.add(body.takeBytes());
  final isTurned = orientation >= 5;
  return CleanPicture(
    bytes: clean.takeBytes(),
    mimeType: 'image/jpeg',
    extension: 'jpg',
    width: isTurned ? height : width,
    height: isTurned ? width : height,
    takenAt: takenAt,
  );
}

/// An Exif segment that says nothing but which way is up.
List<int> _orientationSegment(int orientation) => [
  0xff, 0xe1, 0, 34, // APP1 and its length
  0x45, 0x78, 0x69, 0x66, 0, 0, // Exif
  0x4d, 0x4d, 0, 42, 0, 0, 0, 8, // big endian, one directory
  0, 1, // one entry
  0x01, 0x12, 0, 3, 0, 0, 0, 1, 0, orientation, 0, 0,
  0, 0, 0, 0, // no further directory
];

/// The two facts read from Exif.
final class _Exif {
  const _Exif({this.orientation, this.takenAt});

  factory _Exif.read(Uint8List tiff) {
    if (tiff.length < 8) return const _Exif();
    final endian = tiff[0] == 0x49 ? Endian.little : Endian.big;
    final data = ByteData.sublistView(tiff);
    int? orientation;
    DateTime? takenAt;
    void directory(int offset, {required bool isFirst}) {
      if (offset < 8 || offset + 2 > tiff.length) return;
      final count = data.getUint16(offset, endian);
      for (var i = 0; i < count; i++) {
        final entry = offset + 2 + i * 12;
        if (entry + 12 > tiff.length) return;
        final tag = data.getUint16(entry, endian);
        if (tag == 0x0112) {
          final value = data.getUint16(entry + 8, endian);
          if (value >= 1 && value <= 8) orientation = value;
        } else if (tag == 0x8769 && isFirst) {
          directory(data.getUint32(entry + 8, endian), isFirst: false);
        } else if (tag == 0x9003) {
          final start = data.getUint32(entry + 8, endian);
          if (start + 19 <= tiff.length) {
            takenAt = _date(String.fromCharCodes(tiff, start, start + 19));
          }
        }
      }
    }

    directory(data.getUint32(4, endian), isFirst: true);
    return _Exif(orientation: orientation, takenAt: takenAt);
  }

  final int? orientation;
  final DateTime? takenAt;

  /// `YYYY:MM:DD HH:MM:SS`.
  static DateTime? _date(String text) {
    final match = RegExp(r'^(\d{4}):(\d\d):(\d\d) (\d\d):(\d\d):(\d\d)$')
        .firstMatch(text);
    if (match == null) return null;
    final parts = [for (var i = 1; i <= 6; i++) int.parse(match[i]!)];
    if (parts[0] == 0) return null;
    return DateTime(parts[0], parts[1], parts[2], parts[3], parts[4], parts[5]);
  }
}

const _pngMetadata = {'eXIf', 'tEXt', 'zTXt', 'iTXt', 'tIME'};

CleanPicture? _cleanPng(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  final clean = BytesBuilder(copy: false)
    ..add(Uint8List.sublistView(bytes, 0, 8));
  int? width;
  int? height;
  var at = 8;
  while (at + 12 <= bytes.length) {
    final end = at + 12 + data.getUint32(at);
    if (end > bytes.length) return null;
    final type = String.fromCharCodes(bytes, at + 4, at + 8);
    if (type == 'IHDR' && end - at >= 25) {
      width = data.getUint32(at + 8);
      height = data.getUint32(at + 12);
    }
    if (!_pngMetadata.contains(type)) {
      clean.add(Uint8List.sublistView(bytes, at, end));
    }
    at = end;
    if (type == 'IEND') break;
  }
  if (width == null) return null;
  return CleanPicture(
    bytes: clean.takeBytes(),
    mimeType: 'image/png',
    extension: 'png',
    width: width,
    height: height,
  );
}
