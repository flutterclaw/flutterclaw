import 'package:flutter/foundation.dart';

enum FcSoundState {
  /// Nothing plays, or it is held.
  still,

  /// It has to be fetched first.
  loading,
  playing,
}

/// A recording that can be played where it stands. Tells when [state], [length] or
/// [speed] change. [place] moves on without telling.
abstract interface class FcSound implements Listenable {
  FcSoundState get state;

  /// Where it is now, or where it will begin.
  Duration get place;

  /// Null when nobody knows it yet.
  Duration? get length;

  /// 1 is the speed at which it was recorded.
  double get speed;

  void play();
  void pause();
  void seek(Duration place);

  /// Goes on to the next speed.
  void turnSpeed();
}
