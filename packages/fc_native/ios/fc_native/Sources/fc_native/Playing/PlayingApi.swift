import Flutter

/// The contract for what plays, on the lock screen and in the control center. See `Playing`.
@MainActor
final class PlayingApi: @preconcurrency PlayingHostApi {
  private let playing: Playing

  init(_ playing: Playing) {
    self.playing = playing
  }

  func events() -> AsyncThrowingStream<any PlayingEvent, any Error> { playing.events.stream() }

  func show(now: PlayingNow) { playing.show(now) }

  func hide() { playing.hide() }
}
