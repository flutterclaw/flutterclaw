import 'dart:typed_data';

import '../line.g.dart';
import 'native_exception.dart';
import 'shared_events.dart';

/// The microphone and the loudspeaker for a live call. Taking the sound from
/// other apps is the business of the caller, before [start].
abstract interface class NativeLine {
  /// Broadcast. Begin to listen before [start].
  Stream<LineEvent> get events;

  /// Turns the microphone on, after asking for it if that never happened. Fails
  /// with [NativeErrorCode.permission], with [NativeErrorCode.background] when
  /// it cannot be asked for now, and with [NativeErrorCode.failed] when
  /// something else holds the microphone. Without [isCall] it only listens, and
  /// [play] does nothing.
  Future<void> start({bool isCall = true});

  /// Plays [pcm], 24000 samples per second, after everything given before.
  Future<void> play(Uint8List pcm);

  /// Silence at once. What was given before is not played.
  Future<void> hush();

  /// Whether what the microphone hears is thrown away at once.
  Future<void> setMuted({required bool isMuted});

  /// Turns everything off.
  Future<void> stop();
}

final class PlatformLine implements NativeLine {
  PlatformLine([LineHostApi? api]) : _api = api ?? LineHostApi();

  final LineHostApi _api;
  late final _events = SharedEvents(_api.events);

  @override
  Stream<LineEvent> get events => _events.stream;

  @override
  Future<void> start({bool isCall = true}) => calling(() => _api.start(isCall));

  @override
  Future<void> play(Uint8List pcm) => wishing(() => _api.play(pcm));

  @override
  Future<void> hush() => wishing(_api.hush);

  @override
  Future<void> setMuted({required bool isMuted}) =>
      wishing(() => _api.setMuted(isMuted));

  @override
  Future<void> stop() => wishing(_api.stop);
}
