import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

/// Takes a stream of bytes apart in pieces of a known length.
///
/// Throws a [FormatException] when the stream ends before that.
final class ByteReader {
  ByteReader(Stream<List<int>> source) : _source = StreamIterator(source);

  final StreamIterator<List<int>> _source;
  Uint8List _rest = Uint8List(0);

  /// The next bytes, at most [limit]. Empty at the end.
  Future<Uint8List> _next(int limit) async {
    while (_rest.isEmpty) {
      if (!await _source.moveNext()) return _rest;
      final chunk = _source.current;
      _rest = chunk is Uint8List ? chunk : Uint8List.fromList(chunk);
    }
    final length = min(limit, _rest.length);
    final taken = Uint8List.sublistView(_rest, 0, length);
    _rest = Uint8List.sublistView(_rest, length);
    return taken;
  }

  /// Up to [length] bytes; fewer only at the end.
  Future<Uint8List> takeUpTo(int length) async {
    final taken = BytesBuilder(copy: false);
    while (taken.length < length) {
      final chunk = await _next(length - taken.length);
      if (chunk.isEmpty) break;
      taken.add(chunk);
    }
    return taken.takeBytes();
  }

  Future<Uint8List> take(int length) async {
    final taken = await takeUpTo(length);
    return taken.length == length ? taken : throw _short;
  }

  Stream<Uint8List> takeChunks(int length) async* {
    var left = length;
    while (left > 0) {
      final chunk = await _next(left);
      if (chunk.isEmpty) throw _short;
      left -= chunk.length;
      yield chunk;
    }
  }

  Future<void> skip(int length) => takeChunks(length).drain();

  Future<void> close() => _source.cancel();

  static const FormatException _short = FormatException('The end is missing');
}
