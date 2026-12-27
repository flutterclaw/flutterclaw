import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'document_problem.dart';

/// The files inside a ZIP archive, unpacked one at a time and never further
/// than a limit.
///
/// What the archive says about sizes is not believed: a file of a few kilobytes
/// can unpack to gigabytes. Unpacking stops as soon as a limit is reached and
/// what there is until then is used, so that the start of a huge sheet can
/// still be read.
final class ZipParts {
  ZipParts(
    this._bytes, {
    this.maxPartBytes = 32 * 1024 * 1024,
    int maxTotalBytes = 64 * 1024 * 1024,
  }) : _left = maxTotalBytes {
    _readDirectory();
  }

  static const int _maxEntries = 20000;
  static const int _endLength = 22;

  /// The packed data is handed over in pieces, because each byte of it can
  /// become a thousand.
  static const int _piece = 4096;

  final Uint8List _bytes;
  final int maxPartBytes;
  int _left;
  final Map<String, _Entry> _entries = {};

  late final ByteData _data = ByteData.sublistView(_bytes);

  Iterable<String> get names => _entries.keys;

  bool has(String name) => _entries.containsKey(name);

  /// Whether anything was cut off at a limit.
  bool wasCut = false;

  /// The text of the part [name], or null when there is none.
  String? text(String name) {
    final bytes = read(name);
    if (bytes == null) return null;
    if (bytes.length > 1 && bytes[0] == 0xff && bytes[1] == 0xfe) {
      return _utf16(bytes, Endian.little);
    }
    if (bytes.length > 1 && bytes[0] == 0xfe && bytes[1] == 0xff) {
      return _utf16(bytes, Endian.big);
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  Uint8List? read(String name) {
    final entry = _entries[name];
    if (entry == null) return null;
    final start = _startOf(entry);
    final end = min(start + entry.packed, _bytes.length);
    if (start > end) throw _damaged;
    final packed = Uint8List.sublistView(_bytes, start, end);
    final limit = min(maxPartBytes, _left);
    final Uint8List out;
    switch (entry.method) {
      case 0:
        out = Uint8List.sublistView(packed, 0, min(packed.length, limit));
        if (packed.length > limit) wasCut = true;
      case 8:
        out = _inflate(packed, limit);
      default:
        throw _damaged;
    }
    _left -= out.length;
    return out;
  }

  Uint8List _inflate(Uint8List packed, int limit) {
    final out = _LimitedSink(limit);
    final input = ZLibDecoder(raw: true).startChunkedConversion(out);
    try {
      for (var at = 0; at < packed.length && !out.isFull; at += _piece) {
        input.add(
          Uint8List.sublistView(packed, at, min(at + _piece, packed.length)),
        );
      }
      if (!out.isFull) input.close();
    } on FormatException {
      // The beginning of a damaged file is better than nothing.
      if (out.length == 0) throw _damaged;
      wasCut = true;
    }
    if (out.isFull) wasCut = true;
    return out.takeBytes();
  }

  void _readDirectory() {
    final end = _findEnd();
    final count = _data.getUint16(end + 10, Endian.little);
    var at = _data.getUint32(end + 16, Endian.little);
    for (var i = 0; i < min(count, _maxEntries); i++) {
      if (at + 46 > _bytes.length ||
          _data.getUint32(at, Endian.little) != 0x02014b50) {
        throw _damaged;
      }
      final flags = _data.getUint16(at + 8, Endian.little);
      if (flags & 1 != 0) {
        throw const DocumentProblem('It is protected with a password.');
      }
      final nameLength = _data.getUint16(at + 28, Endian.little);
      final extra = _data.getUint16(at + 30, Endian.little);
      final comment = _data.getUint16(at + 32, Endian.little);
      final nameEnd = at + 46 + nameLength;
      if (nameEnd > _bytes.length) throw _damaged;
      final name = utf8.decode(
        Uint8List.sublistView(_bytes, at + 46, nameEnd),
        allowMalformed: true,
      );
      _entries[name.replaceAll(r'\', '/')] = _Entry(
        method: _data.getUint16(at + 10, Endian.little),
        packed: _data.getUint32(at + 20, Endian.little),
        header: _data.getUint32(at + 42, Endian.little),
      );
      at = nameEnd + extra + comment;
    }
  }

  int _findEnd() {
    final last = _bytes.length - _endLength;
    for (var at = last; at >= max(0, last - 0xffff); at--) {
      if (_bytes[at] == 0x50 &&
          _data.getUint32(at, Endian.little) == 0x06054b50) {
        return at;
      }
    }
    throw _damaged;
  }

  /// Where the data of [entry] begins: behind a second header, whose length can
  /// differ from what the directory says.
  int _startOf(_Entry entry) {
    final at = entry.header;
    if (at + 30 > _bytes.length ||
        _data.getUint32(at, Endian.little) != 0x04034b50) {
      throw _damaged;
    }
    return at +
        30 +
        _data.getUint16(at + 26, Endian.little) +
        _data.getUint16(at + 28, Endian.little);
  }

  static String _utf16(Uint8List bytes, Endian order) {
    final data = ByteData.sublistView(bytes);
    return String.fromCharCodes([
      for (var i = 2; i + 1 < bytes.length; i += 2) data.getUint16(i, order),
    ]);
  }

  static const DocumentProblem _damaged = DocumentProblem('It is damaged.');
}

final class _Entry {
  const _Entry({
    required this.method,
    required this.packed,
    required this.header,
  });

  final int method;
  final int packed;
  final int header;
}

final class _LimitedSink implements Sink<List<int>> {
  _LimitedSink(this._limit);

  final int _limit;
  final BytesBuilder _out = BytesBuilder(copy: false);

  int get length => _out.length;
  bool get isFull => _out.length >= _limit;

  Uint8List takeBytes() => _out.takeBytes();

  @override
  void add(List<int> data) {
    final room = _limit - _out.length;
    if (room <= 0) return;
    _out.add(data.length <= room ? data : data.sublist(0, room));
  }

  @override
  void close() {}
}
