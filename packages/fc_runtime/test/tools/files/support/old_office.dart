import 'dart:convert';
import 'dart:typed_data';

/// Files of Office until 2003, built as far as the tests need it.

List<int> u16(int value) => [value & 0xff, value >> 8 & 0xff];
List<int> u32(int value) => [...u16(value), ...u16(value >> 16)];
List<int> f64(double value) =>
    (ByteData(8)..setFloat64(0, value, Endian.little)).buffer.asUint8List();

const int _end = 0xfffffffe;
const int _free = 0xffffffff;

/// A compound file with these [streams]. Small ones go to the stream for small
/// ones, as the format wants it.
Uint8List compoundFile(Map<String, List<int>> streams) {
  final sectors = <List<int>>[];
  final next = <int>[];
  int addChain(List<int> bytes) {
    final start = sectors.length;
    for (var at = 0; at < bytes.length; at += 512) {
      final part = bytes.skip(at).take(512).toList();
      sectors.add([...part, ...List.filled(512 - part.length, 0)]);
      next.add(at + 512 < bytes.length ? sectors.length : _end);
    }
    return start;
  }

  final small = <int>[];
  final nextSmall = <int>[];
  final places = <String, int>{};
  streams.forEach((name, bytes) {
    if (bytes.length >= 4096) {
      places[name] = addChain(bytes);
      return;
    }
    places[name] = nextSmall.length;
    for (var at = 0; at < bytes.length; at += 64) {
      final part = bytes.skip(at).take(64).toList();
      small.addAll([...part, ...List.filled(64 - part.length, 0)]);
      nextSmall.add(at + 64 < bytes.length ? nextSmall.length + 1 : _end);
    }
  });
  final smallStart = small.isEmpty ? _end : addChain(small);
  final tableStart = nextSmall.isEmpty
      ? _end
      : addChain([
          for (final place in nextSmall) ...u32(place),
          for (var i = nextSmall.length; i % 128 != 0; i++) ...u32(_free),
        ]);

  List<int> entry(
    String name,
    int type, {
    int right = _free,
    int child = _free,
    int start = 0,
    int size = 0,
  }) {
    final text = [for (final unit in name.codeUnits) ...u16(unit)];
    return [
      ...text,
      ...List.filled(64 - text.length, 0),
      ...u16(text.length + 2),
      type, 1, //
      ...u32(_free), ...u32(right), ...u32(child),
      ...List.filled(36, 0),
      ...u32(start), ...u32(size), 0, 0, 0, 0,
    ];
  }

  final names = streams.keys.toList();
  final directory = addChain([
    ...entry(
      'Root Entry',
      5,
      child: names.isEmpty ? _free : 1,
      start: smallStart,
      size: small.length,
    ),
    for (final (index, name) in names.indexed)
      ...entry(
        name,
        2,
        right: index + 1 < names.length ? index + 2 : _free,
        start: places[name]!,
        size: streams[name]!.length,
      ),
  ]);
  // The table has to have room for its own sectors as well.
  final tables = (sectors.length + 1 + sectors.length ~/ 128) ~/ 128 + 1;
  final table = [
    ...next,
    for (var i = 0; i < tables; i++) 0xfffffffd,
    for (var i = next.length + tables; i % 128 != 0; i++) _free,
  ];
  return Uint8List.fromList([
    0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1, //
    ...List.filled(16, 0),
    ...u16(0x3e), ...u16(3), ...u16(0xfffe), ...u16(9), ...u16(6),
    ...List.filled(10, 0),
    ...u32(tables), ...u32(directory), ...u32(0), ...u32(4096),
    ...u32(tableStart), ...u32(1), ...u32(_end), ...u32(0),
    for (var i = 0; i < 109; i++)
      ...u32(i < tables ? sectors.length + i : _free),
    for (final sector in sectors) ...sector,
    for (final place in table) ...u32(place),
  ]);
}

List<int> record(int type, List<int> data) => [
  ...u16(type),
  ...u16(data.length),
  ...data,
];

/// A text with its length in front, in one byte for each character if it can.
List<int> longText(String text) => [...u16(text.length), ..._characters(text)];

List<int> _characters(String text) => text.codeUnits.every((unit) => unit < 256)
    ? [0, ...latin1.encode(text)]
    : [1, for (final unit in text.codeUnits) ...u16(unit)];

List<int> _begin(int kind) =>
    record(0x809, [...u16(0x600), ...u16(kind), ...List.filled(12, 0)]);

/// The stream of a workbook. The styles of its cells have the number formats
/// [formats], and [globals] are more records of the whole workbook.
List<int> workbook(
  Map<String, List<List<int>>> sheets, {
  List<List<int>> globals = const [],
  List<int> formats = const [0],
}) {
  final contents = [
    for (final cells in sheets.values)
      [..._begin(0x10), ...cells.expand((cell) => cell), ...record(0x0a, [])],
  ];
  List<int> head(int start) {
    var at = start;
    return [
      ..._begin(5),
      for (final format in formats)
        ...record(0xe0, [0, 0, ...u16(format), ...List.filled(16, 0)]),
      for (final (index, name) in sheets.keys.indexed)
        ...record(0x85, [
          ...u32(index == 0 ? at : at += contents[index - 1].length),
          0, 0, name.length, ..._characters(name), //
        ]),
      ...globals.expand((data) => data),
      ...record(0x0a, []),
    ];
  }

  return [...head(head(0).length), ...contents.expand((content) => content)];
}
