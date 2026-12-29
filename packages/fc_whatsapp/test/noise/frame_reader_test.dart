import 'dart:math';
import 'dart:typed_data';

import 'package:fc_whatsapp/src/noise/frame_reader.dart';
import 'package:fc_whatsapp/src/noise/noise_state.dart';
import 'package:test/test.dart';

void main() {
  test('cuts the same frames however they arrive', () {
    final random = Random(1);
    final frames = [
      for (final length in [0, 1, 2, 3, 255, 256, 70000, 0, 5])
        Uint8List.fromList(List.generate(length, (_) => random.nextInt(256))),
    ];
    final stream = Uint8List.fromList([
      for (final frame in frames) ...frameOf(frame),
    ]);
    for (final size in [1, 2, 3, 4, 7, 1000, stream.length]) {
      final reader = FrameReader();
      final read = <Uint8List>[];
      for (var at = 0; at < stream.length; at += size) {
        read.addAll(
          reader.add(stream.sublist(at, min(at + size, stream.length))),
        );
      }
      expect(read, frames, reason: 'in pieces of $size');
    }
  });

  test('puts a large frame together without copying it for each piece', () {
    final frame = frameOf(Uint8List(8 * 1024 * 1024));
    final reader = FrameReader();
    final watch = Stopwatch()..start();
    var frames = 0;
    for (var at = 0; at < frame.length; at += 512) {
      final end = min(at + 512, frame.length);
      frames += reader.add(Uint8List.sublistView(frame, at, end)).length;
    }
    expect(frames, 1);
    expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
  });

  test('refuses a frame that is too long as soon as it says so', () {
    final reader = FrameReader(maxBytes: 100);
    expect(reader.add(frameOf(Uint8List(100))), hasLength(1));
    expect(
      () => reader.add(Uint8List.fromList([0, 0, 101])),
      throwsFormatException,
    );
  });

  test('does not write what no frame can hold', () {
    expect(() => frameOf(Uint8List(maxFrameBytes + 1)), throwsArgumentError);
  });
}
