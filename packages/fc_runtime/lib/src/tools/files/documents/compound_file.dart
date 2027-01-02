import 'dart:math';
import 'dart:typed_data';

import 'document_problem.dart';

/// The streams of a compound file, the container of Office until 2003 and of
/// newer files with a password. It is a small file system: sectors, and tables
/// that say which one comes next.
///
/// Every number in it can be a lie, so that a chain never has more steps than
/// the file has sectors.
final class CompoundFile {
  CompoundFile(this._bytes) : _data = ByteData.sublistView(_bytes) {
    if (_bytes.length < _headerSize) throw _damaged;
    final shift = _data.getUint16(30, Endian.little);
    final smallShift = _data.getUint16(32, Endian.little);
    if (shift != 9 && shift != 12 || smallShift != 6) throw _damaged;
    _sectorSize = 1 << shift;
    _smallSize = 1 << smallShift;
    _sectors = _bytes.length ~/ _sectorSize + 1;
    _next = _tableOfSectors();
    _readDirectory(_whole(_u32(48)));
    _nextSmall = Uint32List.sublistView(_whole(_u32(60), mayBeMissing: true));
  }

  static const int _headerSize = 512;
  static const int _entrySize = 128;
  static const DocumentProblem _damaged = DocumentProblem('It is damaged.');

  /// Higher numbers stand for the end of a chain and for free sectors.
  static const int _lastSector = 0xfffffffa;

  final Uint8List _bytes;
  final ByteData _data;
  late final int _sectorSize;
  late final int _smallSize;
  late final int _sectors;

  /// Which sector follows each one, for the whole file and for the stream that
  /// holds all small ones.
  late final Uint32List _next;
  late final Uint32List _nextSmall;

  final Map<String, _Entry> _entries = {};
  late final Uint8List _small = switch (_root) {
    final root? => _whole(root.start, mayBeMissing: true),
    null => Uint8List(0),
  };
  _Entry? _root;

  /// Whether there is a stream or a folder called [name] at the top. What is
  /// further down belongs to other files that were put into this one.
  bool has(String name) => _entries.containsKey(name.toLowerCase());

  /// The content of the stream [name], null when there is none.
  Uint8List? read(String name) {
    final entry = _entries[name.toLowerCase()];
    if (entry == null || !entry.isStream) return null;
    if (entry.size == 0) return Uint8List(0);
    final whole = entry.size < _u32(56)
        ? _chain(entry.start, _nextSmall, _smallSize, _small, 0)
        : _whole(entry.start);
    return Uint8List.sublistView(whole, 0, min(entry.size, whole.length));
  }

  int _u32(int offset) => _data.getUint32(offset, Endian.little);

  Uint8List _whole(int start, {bool mayBeMissing = false}) =>
      mayBeMissing && start >= _lastSector
      ? Uint8List(0)
      : _chain(start, _next, _sectorSize, _bytes, _sectorSize);

  /// The sectors from [start] on, one behind the other. Sector 0 begins at
  /// [offset] in [source].
  Uint8List _chain(
    int start,
    Uint32List next,
    int size,
    Uint8List source,
    int offset,
  ) {
    final chain = <int>[];
    for (var at = start; at < _lastSector; at = next[at]) {
      // The last sector of a file is not always whole.
      if (at >= next.length || at * size + offset >= source.length) {
        throw _damaged;
      }
      chain.add(at);
      if (chain.length > next.length) throw _damaged;
    }
    final out = Uint8List(chain.length * size);
    for (final (index, at) in chain.indexed) {
      final from = at * size + offset;
      out.setRange(
        index * size,
        index * size + min(size, source.length - from),
        source,
        from,
      );
    }
    return out;
  }

  /// The table that says which sector follows each one. Its own sectors are
  /// listed in the header, and in a chain of more lists in a large file.
  Uint32List _tableOfSectors() {
    final places = <int>[for (var i = 0; i < 109; i++) _u32(76 + i * 4)];
    final perSector = _sectorSize ~/ 4;
    for (var more = _u32(68); more < _lastSector;) {
      final from = (more + 1) * _sectorSize;
      if (places.length > _sectors + 109 ||
          from + _sectorSize > _bytes.length) {
        throw _damaged;
      }
      for (var i = 0; i < perSector - 1; i++) {
        places.add(_u32(from + i * 4));
      }
      more = _u32(from + _sectorSize - 4);
    }
    final table = <int>[];
    for (final place in places) {
      if (place >= _lastSector || table.length > _sectors) break;
      final from = (place + 1) * _sectorSize;
      if (from + _sectorSize > _bytes.length) throw _damaged;
      for (var i = 0; i < perSector; i++) {
        table.add(_u32(from + i * 4));
      }
    }
    return Uint32List.fromList(table);
  }

  void _readDirectory(Uint8List directory) {
    final data = ByteData.sublistView(directory);
    final count = directory.length ~/ _entrySize;
    int number(int index, int offset) =>
        data.getUint32(index * _entrySize + offset, Endian.little);

    if (count == 0) throw _damaged;
    _root = _Entry(start: number(0, 116), size: number(0, 120), isStream: true);
    final seen = <int>{};
    final open = [number(0, 76)];
    while (open.isNotEmpty) {
      final index = open.removeLast();
      if (index >= count || !seen.add(index)) continue;
      final at = index * _entrySize;
      final length = data.getUint16(at + 64, Endian.little).clamp(2, 64);
      final name = String.fromCharCodes([
        for (var i = 0; i < length - 2; i += 2)
          data.getUint16(at + i, Endian.little),
      ]);
      _entries[name.toLowerCase()] = _Entry(
        start: number(index, 116),
        size: number(index, 120),
        isStream: directory[at + 66] == 2,
      );
      open
        ..add(number(index, 68))
        ..add(number(index, 72));
    }
  }
}

final class _Entry {
  const _Entry({
    required this.start,
    required this.size,
    required this.isStream,
  });

  final int start;
  final int size;
  final bool isStream;
}
