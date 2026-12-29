import '../playing.g.dart';
import 'native_exception.dart';
import 'shared_events.dart';

/// What the app plays, on the lock screen, in the control center, on headphones
/// and on a watch.
abstract interface class NativePlaying {
  /// What the user pressed there. Broadcast. Begin to listen before [show].
  Stream<PlayingEvent> get events;

  /// Shows [now], or changes what is shown. On Android the app goes on in the
  /// background from here on until [hide], if the system allows it.
  Future<void> show(PlayingNow now);

  Future<void> hide();
}

final class PlatformPlaying implements NativePlaying {
  PlatformPlaying([PlayingHostApi? api]) : _api = api ?? PlayingHostApi();

  final PlayingHostApi _api;
  late final _events = SharedEvents(_api.events);

  @override
  Stream<PlayingEvent> get events => _events.stream;

  @override
  Future<void> show(PlayingNow now) => wishing(() => _api.show(now));

  @override
  Future<void> hide() => wishing(_api.hide);
}
