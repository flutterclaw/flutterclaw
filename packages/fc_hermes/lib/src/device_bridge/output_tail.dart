import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

/// Keeps the end of an output of any length, because that is where the result
/// is.
final class OutputTail {
  OutputTail([this.limit = 1024 * 1024]);

  final int limit;
  final Queue<Uint8List> _chunks = Queue();
  int _length = 0;
  bool _isTruncated = false;

  bool get isTruncated => _isTruncated;

  void add(List<int> bytes) {
    final chunk = bytes.length > limit
        ? Uint8List.fromList(bytes.sublist(bytes.length - limit))
        : Uint8List.fromList(bytes);
    if (chunk.length < bytes.length) _isTruncated = true;
    _chunks.addLast(chunk);
    _length += chunk.length;
    while (_length > limit) {
      _isTruncated = true;
      final first = _chunks.removeFirst();
      final excess = _length - limit;
      if (first.length > excess) {
        _chunks.addFirst(Uint8List.sublistView(first, excess));
        _length = limit;
      } else {
        _length -= first.length;
      }
    }
  }

  /// The text, without the rest of a character that was cut in two.
  String get text {
    final builder = BytesBuilder(copy: false);
    _chunks.forEach(builder.add);
    final bytes = builder.takeBytes();
    var start = 0;
    if (_isTruncated) {
      while (start < bytes.length && start < 3 && bytes[start] & 0xC0 == 0x80) {
        start++;
      }
    }
    return utf8.decode(
      Uint8List.sublistView(bytes, start),
      allowMalformed: true,
    );
  }
}
