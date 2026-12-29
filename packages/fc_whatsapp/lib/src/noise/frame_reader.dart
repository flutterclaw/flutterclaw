import 'dart:typed_data';

import 'noise_state.dart';

/// Cuts what arrives into frames. Several frames can come in one message of the
/// WebSocket, and one frame can be spread over several.
final class FrameReader {
  FrameReader({this.maxBytes = maxFrameBytes});

  /// How long a frame may be from now on. Before the server has proved who it is,
  /// there is no reason to keep much for it.
  int maxBytes;

  final BytesBuilder _waiting = BytesBuilder(copy: false);

  /// How many bytes have to be there before it is worth looking again.
  int _needed = 3;

  /// The frames that are complete with [data], without their length. Throws a
  /// [FormatException] for a frame that is too long, after which the connection
  /// is of no use.
  List<Uint8List> add(Uint8List data) {
    _waiting.add(data);
    if (_waiting.length < _needed) return const [];
    final bytes = _waiting.takeBytes();
    final frames = <Uint8List>[];
    var at = 0;
    while (true) {
      final left = bytes.length - at;
      if (left < 3) {
        _needed = 3;
        break;
      }
      final length = bytes[at] << 16 | bytes[at + 1] << 8 | bytes[at + 2];
      if (length > maxBytes) throw const FormatException('Frame: too long');
      if (left < 3 + length) {
        _needed = 3 + length;
        break;
      }
      frames.add(Uint8List.sublistView(bytes, at + 3, at + 3 + length));
      at += 3 + length;
    }
    if (at < bytes.length) _waiting.add(bytes.sublist(at));
    return frames;
  }
}
