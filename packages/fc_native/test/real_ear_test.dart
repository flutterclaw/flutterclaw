import 'dart:io';
import 'dart:typed_data';

import 'package:fc_native/fc_native.dart';
import 'package:fc_native/src/hearing.g.dart' show HearingHostApi;
import 'package:flutter_test/flutter_test.dart';

/// Hears a real recording with the real TinyASR, on a computer with Linux:
///
///     FC_TINYASR=<directory> flutter test test/real_ear_test.dart
///
/// The directory holds `libtinyasr.so` for this computer, which
/// scripts/build-tinyasr.sh leaves in `.tinyasr-build/host`; `model.tzf` and
/// `voice.onnx`, unpacked from the addresses in the app's packs.dart; and
/// `said.pcm` with its language and its words in `said.txt`, one line for each.
void main() {
  final place = Platform.environment['FC_TINYASR'];

  group('the real TinyASR', skip: place == null, () {
    late final NativeEar ear = PlatformEar(
      api: HearingHostApi(),
      library: '$place/libtinyasr.so',
    );
    Future<OpenEar> open() =>
        ear.open(model: '$place/model.tzf', voice: '$place/voice.onnx');
    late final said = File('$place/said.pcm').readAsBytesSync();
    late final about = File('$place/said.txt').readAsLinesSync();
    late final language = about.first;

    Future<String> give(HeardSound sound, int piece) async {
      for (var at = 0; at < said.length; at += piece) {
        final end = at + piece < said.length ? at + piece : said.length;
        await sound.hear(Uint8List.sublistView(said, at, end));
      }
      return sound.finish();
    }

    /// The share of the words that were heard, wherever they stand.
    double share(String heard) {
      final words = heard.toLowerCase().split(RegExp(r'[\s.,;:¿?¡!]+')).toSet();
      final all = about[1].toLowerCase().split(' ');
      return all.where(words.contains).length / all.length;
    }

    test('hears a recording and live sound', () async {
      expect(await ear.isThere(), isTrue);
      final open_ = await open();
      addTearDown(open_.close);
      final recorded = await give(await open_.recording(language), 320000);
      final live = await give(await open_.live(language), 3200);
      printOnFailure('recorded: $recorded\nlive: $live');
      expect(share(recorded), greaterThan(0.75));
      expect(share(live), greaterThan(0.75));
    });

    test('silence says nothing', () async {
      final open_ = await open();
      addTearDown(open_.close);
      final sound = await open_.recording(language);
      await sound.hear(Uint8List(64000));
      expect(await sound.finish(), isEmpty);
    });

    test('what is closed or wrong fails, and nothing crashes', () async {
      final open_ = await open();
      final sound = await open_.live(language);
      open_.close();
      await expectLater(
        sound.hear(Uint8List(3200)),
        throwsA(isA<NativeException>()),
      );
      await expectLater(
        ear.open(model: '$place/said.pcm', voice: '$place/voice.onnx'),
        throwsA(isA<NativeException>()),
      );
    });
  });

  test('without its library it is not there', () async {
    final ear = PlatformEar(api: HearingHostApi(), library: '/nothing.so');
    expect(await ear.isThere(), isFalse);
  });
}
