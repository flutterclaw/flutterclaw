import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// A hash or a MAC over bytes that come one part after the other.
final class RunningHash {
  factory RunningHash.sha256() => RunningHash._(sha256, _Result());
  factory RunningHash.hmac(List<int> key) =>
      RunningHash._(Hmac(sha256, key), _Result());

  RunningHash._(Converter<List<int>, Digest> algorithm, this._result)
    : _input = algorithm.startChunkedConversion(_result);

  final _Result _result;

  /// [finish] closes it.
  // ignore: close_sinks
  final Sink<List<int>> _input;

  void add(List<int> bytes) => _input.add(bytes);

  /// Call it once, at the end.
  Uint8List finish() {
    _input.close();
    return Uint8List.fromList(_result.digest.bytes);
  }
}

final class _Result implements Sink<Digest> {
  late final Digest digest;

  @override
  void add(Digest data) => digest = data;

  @override
  void close() {}
}
