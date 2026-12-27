import 'dart:typed_data';

/// The size of a JPEG in pixels, from its header. Null when there is none.
({int width, int height})? jpegSize(Uint8List bytes) {
  if (bytes.length < 4 || bytes[0] != 0xff || bytes[1] != 0xd8) return null;
  final data = ByteData.sublistView(bytes);
  var at = 2;
  while (at + 9 <= bytes.length) {
    if (bytes[at] != 0xff) return null;
    final marker = bytes[at + 1];
    // Any number of these may stand before a marker.
    if (marker == 0xff) {
      at++;
      continue;
    }
    final isFrame =
        marker >= 0xc0 &&
        marker <= 0xcf &&
        marker != 0xc4 &&
        marker != 0xc8 &&
        marker != 0xcc;
    if (isFrame) {
      return (width: data.getUint16(at + 7), height: data.getUint16(at + 5));
    }
    at += 2 + data.getUint16(at + 2);
  }
  return null;
}
