import 'dart:io';

import 'package:flutter/foundation.dart';

import '../ear/ear_worker.dart';
import '../hearing.g.dart';
import 'native_exception.dart';

/// TinyASR, a recognition of speech that is part of the app. It needs a model for
/// the language, which the app does not have at first, and works without the
/// network and without the recognition of the system.
///
/// All sound is 16000 samples per second for one ear, 16 bits, little endian.
abstract interface class NativeEar {
  /// Whether this phone can run it.
  Future<bool> isThere();

  /// Loads the file [model], and with [voice] the one that tells speech from
  /// noise. They take about 120 MB of memory until [OpenEar.close].
  Future<OpenEar> open({required String model, required String voice});

  /// Writes the recording at [path] to a new file at [to], as [OpenEar] wants
  /// it. False for a kind of file that the phone does not know.
  Future<bool> decode(String path, {required String to});
}

abstract interface class OpenEar {
  /// What somebody says now. [language] is one that the model names.
  Future<HeardSound> live(String language);

  /// What was said before. Slower to give the first words, and more exact.
  Future<HeardSound> recording(String language);

  /// Whatever is still being heard fails with [NativeErrorCode.cancelled].
  void close();
}

/// One piece of sound. It ends with [finish] or [drop].
abstract interface class HeardSound {
  /// Everything that was understood until [pcm], which comes after what was given
  /// before. The last words may still change.
  Future<String> hear(Uint8List pcm);

  /// Everything that was said.
  Future<String> finish();
  Future<void> drop();
}

final class PlatformEar implements NativeEar {
  /// [library] is another file than that of the app, for tests.
  PlatformEar({HearingHostApi? api, this._library})
    : _api = api ?? HearingHostApi();

  final HearingHostApi _api;
  final String? _library;

  late final Future<EarPlace?> _place = _find();

  Future<EarPlace?> _find() async {
    final EarPlace place;
    if (_library != null || Platform.isAndroid) {
      place = (library: _library ?? 'libtinyasr.so', address: null);
    } else {
      final address = await calling(_api.engine, absent: () => null);
      if (address == null) return null;
      place = (library: null, address: address);
    }
    try {
      return functionsAt(place).version() == earVersion ? place : null;
      // Dart says so when there is no such library, as on a processor without one.
      // ignore: avoid_catching_errors
    } on ArgumentError {
      return null;
    }
  }

  @override
  Future<bool> isThere() async => await _place != null;

  @override
  Future<OpenEar> open({required String model, required String voice}) async {
    final place = await _place;
    if (place == null) throw const NativeException.unsupported();
    return _OpenEar(await EarWorker.open(place, model, voice));
  }

  @override
  Future<bool> decode(String path, {required String to}) =>
      calling(() => _api.decode(path, to), absent: () => false);
}

final class _OpenEar implements OpenEar {
  _OpenEar(this._worker);

  final EarWorker _worker;

  @override
  Future<HeardSound> live(String language) async =>
      _HeardSound(_worker, await _worker.begin(language, isLive: true));

  @override
  Future<HeardSound> recording(String language) async =>
      _HeardSound(_worker, await _worker.begin(language, isLive: false));

  @override
  void close() => _worker.close();
}

final class _HeardSound implements HeardSound {
  _HeardSound(this._worker, this._number);

  final EarWorker _worker;
  final int _number;

  @override
  Future<String> hear(Uint8List pcm) => _worker.hear(_number, pcm);

  @override
  Future<String> finish() => _worker.finish(_number);

  @override
  Future<void> drop() => _worker.drop(_number);
}
