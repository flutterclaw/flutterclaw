import 'dart:convert';
import 'dart:typed_data';

import 'package:meta/meta.dart';

/// One frame of `application/vnd.amazon.eventstream`.
@immutable
final class AwsFrame {
  const AwsFrame(this.headers, this.payload);

  /// String headers only; AWS uses no others in responses we read.
  final Map<String, String> headers;
  final Uint8List payload;

  /// `event`, `exception` or `error`.
  String get messageType => headers[':message-type'] ?? 'event';

  /// Name of the event or of the exception.
  String get type =>
      headers[':event-type'] ??
      headers[':exception-type'] ??
      headers[':error-code'] ??
      '';

  String get text => utf8.decode(payload, allowMalformed: true);
}

/// Splits a response body into frames and checks both checksums.
///
/// Throws a [FormatException] for a damaged frame: nothing after it can be
/// trusted, because frames have no separator to search for.
Stream<AwsFrame> decodeAwsFrames(Stream<List<int>> body) async* {
  final buffer = _ByteQueue();
  await for (final chunk in body) {
    buffer.add(chunk);
    for (;;) {
      final frame = _takeFrame(buffer);
      if (frame == null) break;
      yield frame;
    }
  }
  if (buffer.length > 0) {
    throw const FormatException('The event stream ended inside a frame');
  }
}

const int _preludeLength = 12;
const int _maxFrame = 24 * 1024 * 1024;

AwsFrame? _takeFrame(_ByteQueue buffer) {
  if (buffer.length < _preludeLength) return null;
  final prelude = ByteData.sublistView(buffer.peek(_preludeLength));
  final total = prelude.getUint32(0);
  final headerLength = prelude.getUint32(4);
  if (total < _preludeLength + 4 + headerLength || total > _maxFrame) {
    throw const FormatException('Invalid event stream frame length');
  }
  if (crc32(buffer.peek(8)) != prelude.getUint32(8)) {
    throw const FormatException('Damaged event stream prelude');
  }
  if (buffer.length < total) return null;
  final frame = buffer.take(total);
  final view = ByteData.sublistView(frame);
  if (crc32(Uint8List.sublistView(frame, 0, total - 4)) !=
      view.getUint32(total - 4)) {
    throw const FormatException('Damaged event stream frame');
  }
  return AwsFrame(
    _headers(
      Uint8List.sublistView(
        frame,
        _preludeLength,
        _preludeLength + headerLength,
      ),
    ),
    Uint8List.sublistView(frame, _preludeLength + headerLength, total - 4),
  );
}

Map<String, String> _headers(Uint8List bytes) {
  final view = ByteData.sublistView(bytes);
  final headers = <String, String>{};
  var at = 0;
  while (at < bytes.length) {
    final nameLength = bytes[at];
    final name = ascii.decode(
      Uint8List.sublistView(bytes, at + 1, at + 1 + nameLength),
    );
    at += 1 + nameLength;
    final type = bytes[at++];
    // Value sizes by type: two booleans, byte, short, int, long, bytes,
    // string, timestamp, uuid.
    switch (type) {
      case 0 || 1:
        break;
      case 2:
        at += 1;
      case 3:
        at += 2;
      case 4:
        at += 4;
      case 5 || 8:
        at += 8;
      case 6 || 7:
        final length = view.getUint16(at);
        at += 2;
        if (type == 7) {
          headers[name] = utf8.decode(
            Uint8List.sublistView(bytes, at, at + length),
          );
        }
        at += length;
      case 9:
        at += 16;
      default:
        throw FormatException('Unknown event stream header type $type');
    }
  }
  return headers;
}

/// Encodes a frame, for tests and local servers.
Uint8List encodeAwsFrame(Map<String, String> headers, List<int> payload) {
  final head = BytesBuilder();
  for (final MapEntry(:key, :value) in headers.entries) {
    final text = utf8.encode(value);
    head
      ..addByte(key.length)
      ..add(ascii.encode(key))
      ..addByte(7)
      ..add([text.length >> 8, text.length & 0xff])
      ..add(text);
  }
  final headerBytes = head.takeBytes();
  final total = _preludeLength + headerBytes.length + payload.length + 4;
  final frame = Uint8List(total);
  final view = ByteData.sublistView(frame)
    ..setUint32(0, total)
    ..setUint32(4, headerBytes.length);
  view.setUint32(8, crc32(Uint8List.sublistView(frame, 0, 8)));
  frame
    ..setAll(_preludeLength, headerBytes)
    ..setAll(_preludeLength + headerBytes.length, payload);
  view.setUint32(total - 4, crc32(Uint8List.sublistView(frame, 0, total - 4)));
  return frame;
}

final Uint32List _crcTable = Uint32List.fromList([
  for (var n = 0; n < 256; n++) _crcEntry(n),
]);

int _crcEntry(int n) {
  var c = n;
  for (var k = 0; k < 8; k++) {
    c = c.isOdd ? 0xedb88320 ^ (c >> 1) : c >> 1;
  }
  return c;
}

/// CRC-32 as used by zlib.
int crc32(List<int> bytes) {
  var c = 0xffffffff;
  for (final byte in bytes) {
    c = _crcTable[(c ^ byte) & 0xff] ^ (c >> 8);
  }
  return c ^ 0xffffffff;
}

/// Bytes waiting to be cut into frames. Copies only when a frame spans chunks.
final class _ByteQueue {
  Uint8List _bytes = Uint8List(0);
  int _start = 0;

  int get length => _bytes.length - _start;

  void add(List<int> chunk) {
    if (length == 0) {
      _bytes = chunk is Uint8List ? chunk : Uint8List.fromList(chunk);
      _start = 0;
      return;
    }
    final joined = Uint8List(length + chunk.length)
      ..setAll(0, Uint8List.sublistView(_bytes, _start))
      ..setAll(length, chunk);
    _bytes = joined;
    _start = 0;
  }

  Uint8List peek(int count) =>
      Uint8List.sublistView(_bytes, _start, _start + count);

  Uint8List take(int count) {
    final out = peek(count);
    _start += count;
    return out;
  }
}
