import 'dart:collection';

/// A FIFO bounded by entry count and by total size.
final class RingBuffer<T> {
  RingBuffer({
    required this.maxEntries,
    required this.maxBytes,
    required this._sizeOf,
  });

  final int maxEntries;
  final int maxBytes;
  final int Function(T value) _sizeOf;
  final ListQueue<T> _items = ListQueue();
  int _bytes = 0;

  int get length => _items.length;
  int get bytes => _bytes;
  bool get isEmpty => _items.isEmpty;
  bool get isNotEmpty => _items.isNotEmpty;
  T get first => _items.first;
  T get last => _items.last;
  Iterable<T> get values => _items;

  /// Adds [value] and evicts the oldest entries that no longer fit. The newest
  /// entry always stays, even if it exceeds [maxBytes] alone.
  void add(T value) {
    _items.addLast(value);
    _bytes += _sizeOf(value);
    while (_items.length > 1 &&
        (_items.length > maxEntries || _bytes > maxBytes)) {
      _bytes -= _sizeOf(_items.removeFirst());
    }
  }

  /// Replaces the newest entry, for example to merge a text delta into it.
  void replaceLast(T value) {
    _bytes -= _sizeOf(_items.removeLast());
    add(value);
  }

  /// Removes the oldest entry; used to share a budget between buffers.
  T removeFirst() {
    final value = _items.removeFirst();
    _bytes -= _sizeOf(value);
    return value;
  }

  void clear() {
    _items.clear();
    _bytes = 0;
  }
}
