import 'dart:async';

import '../api/native_playing.dart';
import '../playing.g.dart';

/// A lock screen whose controls a test presses.
final class FakePlaying implements NativePlaying {
  final StreamController<PlayingEvent> _events = StreamController.broadcast();

  /// Null while nothing is shown.
  PlayingNow? now;

  /// How often it was taken away.
  int hidden = 0;

  void press(PlayingControl control) =>
      _events.add(PlayingPressed(control: control));

  void move(Duration place) =>
      _events.add(PlayingMoved(placeMillis: place.inMilliseconds));

  @override
  Stream<PlayingEvent> get events => _events.stream;

  @override
  Future<void> show(PlayingNow now) async => this.now = now;

  @override
  Future<void> hide() async {
    hidden++;
    now = null;
  }
}
