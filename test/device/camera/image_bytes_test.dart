import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/camera/image_bytes.dart';

List<int> _segment(int marker, List<int> data) => [
  0xff,
  marker,
  (data.length + 2) >> 8,
  (data.length + 2) & 0xff,
  ...data,
];

/// Exif, little endian, with an orientation, a date and a position block.
List<int> _exif({required int orientation}) {
  final tiff = ByteData(128);
  tiff
    ..setUint8(0, 0x49)
    ..setUint8(1, 0x49)
    ..setUint16(2, 42, Endian.little)
    ..setUint32(4, 8, Endian.little)
    ..setUint16(8, 2, Endian.little)
    ..setUint16(10, 0x0112, Endian.little)
    ..setUint16(12, 3, Endian.little)
    ..setUint32(14, 1, Endian.little)
    ..setUint16(18, orientation, Endian.little)
    ..setUint16(22, 0x8769, Endian.little)
    ..setUint16(24, 4, Endian.little)
    ..setUint32(26, 1, Endian.little)
    ..setUint32(30, 40, Endian.little)
    ..setUint16(40, 1, Endian.little)
    ..setUint16(42, 0x9003, Endian.little)
    ..setUint16(44, 2, Endian.little)
    ..setUint32(46, 20, Endian.little)
    ..setUint32(50, 60, Endian.little);
  final bytes = tiff.buffer.asUint8List();
  bytes.setRange(60, 79, '2027:03:02 10:11:12'.codeUnits);
  bytes.setRange(90, 98, 'GPSPLACE'.codeUnits);
  return [...'Exif'.codeUnits, 0, 0, ...bytes];
}

Uint8List _jpeg({int orientation = 6}) => Uint8List.fromList([
  0xff, 0xd8,
  ..._segment(0xe0, [...'JFIF'.codeUnits, 0]),
  ..._segment(0xe1, _exif(orientation: orientation)),
  ..._segment(0xe1, 'http://ns.adobe.com/xap/ SECRETXMP'.codeUnits),
  ..._segment(0xfe, 'SECRETCOMMENT'.codeUnits),
  ..._segment(0xc0, [8, 0, 100, 0, 200, 3]),
  ..._segment(0xda, [1, 2, 3]),
  // Compressed data with a stuffed byte and a restart marker.
  0x12, 0xff, 0x00, 0x34, 0xff, 0xd0, 0x56,
  0xff, 0xd9,
  // A motion photo appends a video.
  ...'TRAILINGGPS'.codeUnits,
]);

void main() {
  test('metadata and what follows the end are gone, the way up stays', () {
    final clean = cleanPicture(_jpeg())!;
    final text = String.fromCharCodes(clean.bytes);
    expect(text, isNot(contains('GPSPLACE')));
    expect(text, isNot(contains('SECRET')));
    expect(text, isNot(contains('TRAILING')));
    expect(clean.bytes.sublist(clean.bytes.length - 2), [0xff, 0xd9]);
    expect(clean.bytes.sublist(clean.bytes.length - 9), [
      0x12,
      0xff,
      0x00,
      0x34,
      0xff,
      0xd0,
      0x56,
      0xff,
      0xd9,
    ]);
    // Turned a quarter, so width and height change places.
    expect((clean.width, clean.height), (100, 200));
    expect(clean.takenAt, DateTime(2027, 3, 2, 10, 11, 12));
    final again = cleanPicture(clean.bytes)!;
    expect((again.width, again.height), (100, 200));
    expect(again.bytes, clean.bytes);
  });

  test('a straight picture gets no Exif at all', () {
    final clean = cleanPicture(_jpeg(orientation: 1))!;
    expect(String.fromCharCodes(clean.bytes), isNot(contains('Exif')));
    expect((clean.width, clean.height), (200, 100));
  });

  test('a PNG loses its texts', () {
    List<int> chunk(String type, List<int> data) => [
      0, 0, 0, data.length, ...type.codeUnits, ...data, 0, 0, 0, 0, //
    ];
    final png = Uint8List.fromList([
      0x89,
      0x50,
      0x4e,
      0x47,
      0x0d,
      0x0a,
      0x1a,
      0x0a,
      ...chunk('IHDR', [0, 0, 0, 3, 0, 0, 0, 4, 8, 6, 0, 0, 0]),
      ...chunk('eXIf', 'GPS'.codeUnits),
      ...chunk('tEXt', 'SECRET'.codeUnits),
      ...chunk('IDAT', [1, 2]),
      ...chunk('IEND', []),
    ]);
    final clean = cleanPicture(png)!;
    final text = String.fromCharCodes(clean.bytes);
    expect(text, isNot(contains('SECRET')));
    expect(text, contains('IDAT'));
    expect((clean.width, clean.height), (3, 4));
  });

  test('what cannot be cleaned is refused, broken files too', () {
    expect(cleanPicture(Uint8List.fromList('ftypheic....'.codeUnits)), isNull);
    expect(cleanPicture(Uint8List.fromList([0xff, 0xd8, 1, 2])), isNull);
    expect(cleanPicture(_jpeg().sublist(0, 30)), isNull);
  });
}
