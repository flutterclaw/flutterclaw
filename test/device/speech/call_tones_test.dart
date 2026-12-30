import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/speech.dart';
import 'package:flutterclaw/device/camera/temp_files.dart';
import 'package:flutterclaw/device/everyday/music_machine.dart';
import 'package:flutterclaw/device/speech/call_tones.dart';

/// How often a second the sound swings between two moments.
int _pitch(Uint8List samples, int fromMs, int toMs) {
  final all = Int16List.sublistView(samples, fromMs * 48, toMs * 48);
  var ups = 0;
  for (var i = 1; i < all.length; i++) {
    if (all[i - 1] < 0 && all[i] >= 0) ups++;
  }
  return ups * 1000 ~/ (toMs - fromMs);
}

final class _Machine implements MusicMachine {
  _Machine({this.fails = false, this.closing});

  final bool fails;
  final Future<void> Function()? closing;
  final StreamController<void> _ended = StreamController.broadcast();
  Uint8List? loaded;
  bool isClosed = false;

  @override
  Stream<void> get ended => _ended.stream;

  @override
  Future<void> load(Uri source) async {
    if (fails) throw const FormatException('no sound');
    loaded = File.fromUri(source).readAsBytesSync();
  }

  @override
  Future<void> play() async => _ended.add(null);

  @override
  Future<void> close() {
    isClosed = true;
    return closing?.call() ?? Future.value();
  }

  @override
  Object? noSuchMethod(Invocation invocation) => null;
}

void main() {
  test('two tones that rise, and one that falls', () {
    final begun = samplesOf(CallTone.begun);
    expect(lengthOf(CallTone.begun).inMilliseconds, 310);
    expect(_pitch(begun, 0, 100), closeTo(440, 15));
    expect(_pitch(begun, 170, 270), closeTo(587, 15));
    final ended = samplesOf(CallTone.ended);
    expect(lengthOf(CallTone.ended).inMilliseconds, 220);
    expect(_pitch(ended, 0, 100), greaterThan(_pitch(ended, 120, 220) + 40));
    for (final value in [...begun.buffer.asInt16List()]) {
      expect(value.abs(), lessThan(8000));
    }
  });

  for (final fails in [false, true]) {
    test('a talk plays them, and leaves nothing: fails $fails', () async {
      final base = Directory.systemTemp.createTempSync('tones');
      addTearDown(() => base.deleteSync(recursive: true));
      final machine = _Machine(fails: fails);
      await TonePlayer(
        files: TemporaryFiles(base: () async => base),
        create: () => machine,
      ).play(CallTone.ended);
      expect(machine.isClosed, isTrue);
      expect(
        machine.loaded?.sublist(44),
        fails ? isNull : samplesOf(CallTone.ended),
      );
      expect(base.listSync(recursive: true).whereType<File>(), isEmpty);
    });
  }

  for (final (name, closing) in [
    ('does not close', () => Completer<void>().future),
    ('breaks while closing', () => Future<void>.error(StateError('busy'))),
  ]) {
    test('no talk waits for a player that $name', () async {
      final base = Directory.systemTemp.createTempSync('tones');
      addTearDown(() => base.deleteSync(recursive: true));
      await TonePlayer(
        files: TemporaryFiles(base: () async => base),
        create: () => _Machine(closing: closing),
      ).play(CallTone.begun).timeout(const Duration(seconds: 1));
    });
  }
}
