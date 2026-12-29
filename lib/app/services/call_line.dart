import 'package:flutter/foundation.dart';

import 'speech.dart';

/// The microphone and the loudspeaker for a call in which both sides can speak
/// at any time.
abstract interface class CallLine {
  /// Turns both on, after asking for the microphone if that never happened. There
  /// is one at a time.
  ///
  /// Throws a [SpeechUnavailable].
  Future<OpenLine> open();
}

abstract interface class OpenLine {
  /// What the microphone hears, without what [play] was given: 16 bits, one
  /// channel, 16000 samples per second. Broadcast.
  Stream<Uint8List> get heard;

  /// Loudness of the user, from 0 to 1.
  ValueListenable<double> get heardLevel;

  /// Plays [pcm], of 24000 samples per second, after everything given before.
  void play(Uint8List pcm);

  /// Plays [tone] in place of what was not played yet. The microphone hears
  /// nothing meanwhile, and [close] waits for the end of it.
  void ring(CallTone tone);

  /// Whether something of what [play] was given is still to be heard.
  Live<bool> get isPlaying;

  /// Loudness of what is played, from 0 to 1.
  ValueListenable<double> get playedLevel;

  /// Forgets what was not played yet.
  void hush();

  /// Hears nothing meanwhile.
  set isMuted(bool value);

  /// Completes when something else takes the sound away. The line is closed then.
  Future<SpeechBreak> get broken;

  Future<void> close();
}
