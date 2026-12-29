import 'dart:convert';
import 'dart:typed_data';

/// Writes one message in the format of Protocol Buffers. A value of null leaves
/// the field out. The order of the calls is the order of the fields.
final class ProtoWriter {
  final BytesBuilder _out = BytesBuilder(copy: false);

  /// An `int32`, `int64`, `uint32`, `uint64` or `enum`.
  void integer(int field, int? value) {
    if (value == null) return;
    _tag(field, 0);
    _varint(value);
  }

  void boolean(int field, bool? value) =>
      integer(field, value == null ? null : (value ? 1 : 0));

  void fixed32(int field, int? value) {
    if (value == null) return;
    _tag(field, 5);
    _fixed(4, (data) => data.setUint32(0, value, Endian.little));
  }

  void fixed64(int field, int? value) {
    if (value == null) return;
    _tag(field, 1);
    _fixed(8, (data) => data.setInt64(0, value, Endian.little));
  }

  void float32(int field, double? value) {
    if (value == null) return;
    _tag(field, 5);
    _fixed(4, (data) => data.setFloat32(0, value, Endian.little));
  }

  void float64(int field, double? value) {
    if (value == null) return;
    _tag(field, 1);
    _fixed(8, (data) => data.setFloat64(0, value, Endian.little));
  }

  /// `bytes`, or a message that is already written. The list must not change
  /// before [toBytes].
  void bytes(int field, Uint8List? value) {
    if (value == null) return;
    _tag(field, 2);
    _varint(value.length);
    _out.add(value);
  }

  void text(int field, String? value) =>
      bytes(field, value == null ? null : utf8.encode(value));

  void texts(int field, Iterable<String> values) {
    for (final value in values) {
      text(field, value);
    }
  }

  /// The numbers of a repeated field, one by one.
  void integers(int field, Iterable<int> values) {
    for (final value in values) {
      integer(field, value);
    }
  }

  /// The numbers of a repeated field all together, for the fields whose
  /// definition says that they are packed.
  void packed(int field, Iterable<int> values) {
    if (values.isEmpty) return;
    final numbers = ProtoWriter();
    values.forEach(numbers._varint);
    bytes(field, numbers.toBytes());
  }

  /// A field that `ProtoReader.raw` gave, or several in a row.
  void raw(Uint8List? value) {
    if (value != null) _out.add(value);
  }

  /// What was written. The writer is empty after it.
  Uint8List toBytes() => _out.takeBytes();

  void _tag(int field, int type) => _varint(field << 3 | type);

  void _varint(int value) {
    var rest = value;
    while (rest >>> 7 != 0) {
      _out.addByte(rest & 0x7f | 0x80);
      rest = rest >>> 7;
    }
    _out.addByte(rest);
  }

  void _fixed(int length, void Function(ByteData data) set) {
    final bytes = Uint8List(length);
    set(ByteData.sublistView(bytes));
    _out.add(bytes);
  }
}
