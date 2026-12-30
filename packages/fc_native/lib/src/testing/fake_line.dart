import 'dart:async';
import 'dart:typed_data';

import '../api/native_exception.dart';
import '../api/native_line.dart';
import '../line.g.dart';

/// A microphone and a loudspeaker that a test speaks into and listens to.
final class FakeLine implements NativeLine {
  /// Loses what nobody hears, like the native side does.
  final StreamController<LineEvent> _events = StreamController.broadcast(
    sync: true,
  );

  /// What [start] fails with.
  NativeException? error;

  /// What was given and not hushed.
  final BytesBuilder played = BytesBuilder();
  int starts = 0;
  int hushes = 0;
  bool isOn = false;
  bool isMuted = false;

  /// Whether the last [start] was for a call.
  bool? isCall;

  bool get isHeard => _events.hasListener;

  /// The microphone hears [pcm].
  void hear(Uint8List pcm) {
    if (isOn && !isMuted) _events.add(LineHeard(pcm: pcm));
  }

  /// Everything was played.
  void quiet() => _events.add(LineQuiet());

  /// Something of the system fails.
  void breakDown() {
    isOn = false;
    _events.add(LineBroken(message: 'broken'));
  }

  @override
  Stream<LineEvent> get events => _events.stream;

  @override
  Future<void> start({bool isCall = true}) async {
    if (error case final error?) throw error;
    starts++;
    this.isCall = isCall;
    isOn = true;
    isMuted = false;
  }

  @override
  Future<void> play(Uint8List pcm) async {
    if (isOn) played.add(pcm);
  }

  @override
  Future<void> hush() async {
    hushes++;
    played.clear();
  }

  @override
  Future<void> setMuted({required bool isMuted}) async =>
      this.isMuted = isMuted;

  @override
  Future<void> stop() async => isOn = false;
}
