import 'dart:typed_data';

import 'package:fc_mail/fc_mail.dart' show decodeNamed;

import '../charset_guess.dart';

/// One record of an old workbook. Its [parts] are more than one when it was too
/// long and goes on in others.
final class SheetRecord {
  const SheetRecord(this.type, this.parts);

  final int type;
  final List<Uint8List> parts;

  RecordReader reader() => RecordReader(parts);
}

/// The records of [stream] from [start] on. They end where the stream does, also
/// in the middle of one.
Iterable<SheetRecord> recordsOf(Uint8List stream, int start) sync* {
  final data = ByteData.sublistView(stream);
  int? type;
  var parts = <Uint8List>[];
  var at = start;
  while (at + 4 <= stream.length) {
    final next = data.getUint16(at, Endian.little);
    final end = at + 4 + data.getUint16(at + 2, Endian.little);
    if (end > stream.length) break;
    final part = Uint8List.sublistView(stream, at + 4, end);
    at = end;
    if (next == _continue && type != null) {
      parts.add(part);
      continue;
    }
    if (type != null) yield SheetRecord(type, parts);
    type = next;
    parts = [part];
  }
  if (type != null) yield SheetRecord(type, parts);
}

const int _continue = 0x3c;

/// Reads the values of a record one after the other. Throws a [RangeError] when
/// there are fewer than it says.
final class RecordReader {
  RecordReader(this._parts);

  final List<Uint8List> _parts;
  int _part = 0;
  int _at = 0;

  bool get isAtEnd {
    while (_part < _parts.length && _at >= _parts[_part].length) {
      _part++;
      _at = 0;
    }
    return _part >= _parts.length;
  }

  /// The bytes that are left in this part.
  int get left => isAtEnd ? 0 : _parts[_part].length - _at;

  int u8() {
    if (isAtEnd) throw RangeError('The record is too short');
    return _parts[_part][_at++];
  }

  int u16() => u8() | u8() << 8;

  int u32() => u16() | u16() << 16;

  double f64() => ByteData.sublistView(bytes(8)).getFloat64(0, Endian.little);

  Uint8List bytes(int count) =>
      Uint8List.fromList([for (var i = 0; i < count; i++) u8()]);

  void skip(int count) {
    var rest = count;
    while (rest > 0) {
      if (isAtEnd) throw RangeError('The record is too short');
      final step = rest < left ? rest : left;
      _at += step;
      rest -= step;
    }
  }

  /// A number in four bytes: a whole one or the upper half of a broken one, and
  /// either of them may be meant as hundredths.
  double packedNumber() {
    final value = u32();
    final double number;
    if (value & 2 != 0) {
      number = (value.toSigned(32) >> 2).toDouble();
    } else {
      final bytes = ByteData(8)..setUint32(4, value & ~3, Endian.little);
      number = bytes.getFloat64(0, Endian.little);
    }
    return value & 1 != 0 ? number / 100 : number;
  }

  /// A text of [length] characters. Since Excel 97 a byte in front says how they
  /// are stored; older files have one byte for each.
  String text(int length, {required bool isUnicode}) =>
      isUnicode ? _characters(length, isWide: u8() & 1 != 0) : _western(length);

  /// A text with its length in front, and behind it what it looks like and how
  /// it is pronounced, which are skipped.
  String richText() {
    final length = u16();
    final flags = u8();
    final runs = flags & 8 != 0 ? u16() : 0;
    final reading = flags & 4 != 0 ? u32() : 0;
    final text = _characters(length, isWide: flags & 1 != 0);
    skip(runs * 4 + reading);
    return text;
  }

  String _western(int length) => decodeNamed(bytes(length), westernCharset)!;

  String _characters(int length, {required bool isWide}) {
    var wide = isWide;
    final units = <int>[];
    while (units.length < length) {
      if (_part < _parts.length && _at >= _parts[_part].length) {
        // The part that goes on says anew how the characters are stored.
        if (isAtEnd) throw RangeError('The record is too short');
        wide = u8() & 1 != 0;
      }
      units.add(wide ? u16() : u8());
    }
    return String.fromCharCodes(units);
  }
}
