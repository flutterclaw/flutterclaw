import 'dart:typed_data';

/// Kinds of files that are recognized by their first bytes, whatever the name
/// says.
String? sniffImage(List<int> bytes) {
  bool starts(List<int> magic, [int at = 0]) {
    if (bytes.length < at + magic.length) return false;
    for (var i = 0; i < magic.length; i++) {
      if (bytes[at + i] != magic[i]) return false;
    }
    return true;
  }

  if (starts(const [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])) {
    return 'image/png';
  }
  if (starts(const [0xff, 0xd8, 0xff])) return 'image/jpeg';
  if (starts(const [0x47, 0x49, 0x46, 0x38])) return 'image/gif';
  if (starts(const [0x52, 0x49, 0x46, 0x46]) &&
      starts(const [0x57, 0x45, 0x42, 0x50], 8)) {
    return 'image/webp';
  }
  if (starts(const [0x66, 0x74, 0x79, 0x70], 4) &&
      (starts(const [0x68, 0x65, 0x69], 8) ||
          starts(const [0x6d, 0x69, 0x66, 0x31], 8))) {
    return 'image/heic';
  }
  return null;
}

bool isPdf(List<int> bytes) =>
    bytes.length > 4 &&
    bytes[0] == 0x25 &&
    bytes[1] == 0x50 &&
    bytes[2] == 0x44 &&
    bytes[3] == 0x46;

/// Whether [bytes] are something else than text. Looks at the first 8 KB, as
/// `grep` does.
bool looksBinary(Uint8List bytes) {
  final sample = bytes.length > 8192
      ? Uint8List.sublistView(bytes, 0, 8192)
      : bytes;
  if (sample.isEmpty) return false;
  var strange = 0;
  for (final byte in sample) {
    if (byte == 0) return true;
    if (byte < 0x20 && byte != 9 && byte != 10 && byte != 13 && byte != 27) {
      strange++;
    }
  }
  return strange * 10 > sample.length;
}
