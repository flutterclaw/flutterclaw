import 'dart:convert';
import 'dart:typed_data';

/// Reads one message in the format of Protocol Buffers, field by field:
///
/// ```dart
/// while (reader.moveNext()) {
///   switch (reader.field) {
///     case 1:
///       key = reader.bytes();
///   }
/// }
/// ```
///
/// A field nobody asks for is skipped, and [raw] keeps it. Everything here comes
/// from outside, so whatever is not valid ends in a [FormatException].
final class ProtoReader {
  ProtoReader(Uint8List bytes) : this._(bytes, 0);

  ProtoReader._(this._bytes, this._depth)
    : _data = ByteData.sublistView(_bytes);

  /// How deep messages may lie in each other.
  static const maxDepth = 32;

  /// How long a message may be.
  static const maxBytes = 16 * 1024 * 1024;

  /// The highest number a field can have.
  static const maxField = 0x1fffffff;

  final Uint8List _bytes;
  final ByteData _data;
  final int _depth;

  /// Where the present field begins, where its value begins, and where the next
  /// field begins.
  int _start = 0;
  int _value = 0;
  int _next = 0;
  int _field = 0;
  int _type = -1;

  /// The whole message that this reads. It shares its memory with what it lies in.
  Uint8List get source => _bytes;

  /// The number of the present field.
  int get field => _field;

  /// Goes to the next field. False at the end of the message.
  bool moveNext() {
    if (_next == 0 && _bytes.length > maxBytes) {
      throw const FormatException('Protobuf: too long');
    }
    if (_next == _bytes.length) return false;
    _start = _next;
    final (tag, value) = _varintAt(_start);
    _field = tag >>> 3;
    _type = tag & 7;
    if (_field == 0 || _field > maxField) {
      throw const FormatException('Protobuf: invalid field');
    }
    _value = value;
    switch (_type) {
      case 0:
        _next = _varintAt(value).$2;
      case 1:
        _next = _end(value, 8);
      case 2:
        final (length, start) = _varintAt(value);
        _value = start;
        _next = _end(start, length);
      case 5:
        _next = _end(value, 4);
      default:
        throw const FormatException('Protobuf: unknown type of field');
    }
    return true;
  }

  /// The value of an `int32`, `int64`, `uint32`, `uint64` or `enum`. An unsigned
  /// one of 64 bits is negative when its highest bit is set.
  int integer() {
    _expect(0);
    return _varintAt(_value).$1;
  }

  /// The value of a `uint32`, of which only the lower half counts.
  int uint32() => integer() & 0xffffffff;

  bool boolean() => integer() != 0;

  int fixed32() {
    _expect(5);
    return _data.getUint32(_value, Endian.little);
  }

  int fixed64() {
    _expect(1);
    return _data.getInt64(_value, Endian.little);
  }

  double float32() {
    _expect(5);
    return _data.getFloat32(_value, Endian.little);
  }

  double float64() {
    _expect(1);
    return _data.getFloat64(_value, Endian.little);
  }

  /// A copy of the value.
  Uint8List bytes() {
    _expect(2);
    return _bytes.sublist(_value, _next);
  }

  /// The value as text. What is not UTF-8 becomes the replacement character,
  /// because one broken character is no reason to lose a message.
  String text() {
    _expect(2);
    return utf8.decode(
      Uint8List.sublistView(_bytes, _value, _next),
      allowMalformed: true,
    );
  }

  /// The value as a message of its own.
  ProtoReader message() {
    _expect(2);
    if (_depth + 1 >= maxDepth) {
      throw const FormatException('Protobuf: too deep');
    }
    return ProtoReader._(
      Uint8List.sublistView(_bytes, _value, _next),
      _depth + 1,
    );
  }

  /// The numbers of a repeated field, of which there is either one here or, when
  /// they are packed, any number.
  List<int> integers() {
    if (_type == 0) return [integer()];
    _expect(2);
    final values = <int>[];
    var at = _value;
    while (at < _next) {
      final (value, after) = _varintAt(at);
      if (after > _next) throw const FormatException('Protobuf: cut off');
      values.add(value);
      at = after;
    }
    return values;
  }

  /// The present field as it is in the message, with its number and its length.
  /// `ProtoWriter.raw` writes it again.
  Uint8List raw() => _bytes.sublist(_start, _next);

  void _expect(int type) {
    if (_type != type) {
      throw const FormatException('Protobuf: another type of field expected');
    }
  }

  int _end(int start, int length) {
    // A length above 63 bits is negative here.
    if (length < 0 || length > _bytes.length - start) {
      throw const FormatException('Protobuf: cut off');
    }
    return start + length;
  }

  (int, int) _varintAt(int start) {
    var value = 0;
    for (var i = 0; i < 10; i++) {
      if (start + i >= _bytes.length) {
        throw const FormatException('Protobuf: cut off');
      }
      final byte = _bytes[start + i];
      if (i == 9 && byte > 1) break;
      value |= (byte & 0x7f) << (7 * i);
      if (byte < 0x80) return (value, start + i + 1);
    }
    throw const FormatException('Protobuf: number too long');
  }
}

extension CappedList<T> on List<T> {
  /// Adds [value] unless there are [most] already. A repeated field from outside
  /// must not fill the memory with small objects.
  void addCapped(T value, int most) {
    if (length < most) add(value);
  }
}
