import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:logging/logging.dart';

import '../../app/services/speech.dart';
import '../camera/temp_files.dart';
import '../error_kind.dart';
import '../everyday/music_machine.dart';

final _log = Logger('phone.tones');

/// 24000 samples per second, as the line of a call plays them.
const int _rate = 24000;

/// Soft, because a phone may be at the ear.
const double _height = 0.19;

/// [tone] as samples of 16 bits, one channel, 24000 per second: two tones that
/// rise, or one that falls.
Uint8List samplesOf(CallTone tone) {
  final all = switch (tone) {
    CallTone.begun => [
      ..._glide(from: 440, to: 440, milliseconds: 130),
      ...List.filled(_rate * 30 ~/ 1000, 0.0),
      ..._glide(from: 587, to: 587, milliseconds: 150),
    ],
    CallTone.ended => _glide(from: 440, to: 330, milliseconds: 220),
  };
  final bytes = ByteData(all.length * 2);
  for (final (index, value) in all.indexed) {
    bytes.setInt16(index * 2, (value * 32767).round(), Endian.little);
  }
  return bytes.buffer.asUint8List();
}

Duration lengthOf(CallTone tone) =>
    Duration(milliseconds: samplesOf(tone).length ~/ 2 * 1000 ~/ _rate);

/// Swells and fades for a moment, or it would click.
List<double> _glide({
  required double from,
  required double to,
  required int milliseconds,
}) {
  final count = _rate * milliseconds ~/ 1000;
  const fade = _rate * 10 ~/ 1000;
  return [
    for (var i = 0; i < count; i++)
      _height *
          math.min(1, math.min(i, count - i) / fade) *
          math.sin(2 * math.pi * (from + (to - from) * i / count) * i / _rate),
  ];
}

/// [samples] as a file that the player of the system opens.
Uint8List waveFile(Uint8List samples) {
  final head = ByteData(44)
    ..setUint32(0, 0x52494646) // RIFF
    ..setUint32(4, 36 + samples.length, Endian.little)
    ..setUint32(8, 0x57415645) // WAVE
    ..setUint32(12, 0x666D7420) // fmt
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, _rate, Endian.little)
    ..setUint32(28, _rate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little)
    ..setUint32(36, 0x64617461) // data
    ..setUint32(40, samples.length, Endian.little);
  return Uint8List.fromList([...head.buffer.asUint8List(), ...samples]);
}

/// Plays the tones of a talk that has no line of its own, as loud as media. The
/// talk holds the sound.
final class TonePlayer {
  TonePlayer({required this._files, this._create = PluginMusicMachine.new});

  final TemporaryFiles _files;
  final MusicMachine Function() _create;

  /// The user waits for the end of it.
  static const Duration _patience = Duration(seconds: 2);

  /// Completes when [tone] was heard, or could not be: no talk fails because of it.
  Future<void> play(CallTone tone) async {
    MusicMachine? machine;
    String? path;
    try {
      path = await _files.reserve('${tone.name}.wav');
      await File(path).writeAsBytes(waveFile(samplesOf(tone)));
      machine = _create();
      final ended = machine.ended.first;
      // Heard of below, unless loading fails first.
      ended.ignore();
      await machine.load(Uri.file(path)).timeout(_patience);
      await machine.play();
      await ended.timeout(_patience);
    } on Exception catch (error) {
      _log.warning('playing a tone: ${kindOf(error)}');
    }
    // Nobody waits for that: a player can take for ever to close.
    machine?.close().catchError((Object error) {
      _log.warning('closing: ${kindOf(error)}');
    }).ignore();
    if (path != null) await discard(path);
  }
}
