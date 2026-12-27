import Foundation

/// The events of one contract on their way to Dart.
///
/// Dart starts seconds after the process and may be started again while it lives, so events are
/// kept until someone listens. Each one is delivered once.
@MainActor
final class EventHub<Event> {
  /// More than this is only reached when Dart never starts; the oldest go first.
  private static var capacity: Int { 200 }

  private var sink: AsyncThrowingStream<Event, Error>.Continuation?
  private var generation = 0
  private var waiting: [Event] = []

  /// Tells when Dart begins and stops to listen, after what waited was delivered.
  var onListening: ((Bool) -> Void)?

  var isListening: Bool { sink != nil }

  func send(_ event: Event) {
    if let sink {
      yield(event, to: sink)
      return
    }
    waiting.append(event)
    if waiting.count > Self.capacity { waiting.removeFirst(waiting.count - Self.capacity) }
  }

  /// Replaces the listener before, if there is one: Dart was restarted.
  func stream() -> AsyncThrowingStream<Event, Error> {
    sink?.finish()
    generation += 1
    let current = generation
    let (stream, continuation) = AsyncThrowingStream<Event, Error>.makeStream()
    continuation.onTermination = { [weak self] _ in
      Task { @MainActor in self?.stopped(current) }
    }
    sink = continuation
    let events = waiting
    waiting = []
    for event in events { yield(event, to: continuation) }
    onListening?(true)
    return stream
  }

  /// The engine is gone, and with it whoever listened.
  func disconnect() {
    guard let sink else { return }
    self.sink = nil
    sink.finish()
    onListening?(false)
  }

  private func stopped(_ stopped: Int) {
    guard stopped == generation else { return }
    disconnect()
  }

  private func yield(_ event: Event, to sink: AsyncThrowingStream<Event, Error>.Continuation) {
    // The generated event types are plain values that nothing changes after this point.
    nonisolated(unsafe) let event = event
    sink.yield(event)
  }
}
