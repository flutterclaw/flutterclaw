import Flutter

/// The contract for the sound of a call. See `Line`.
@MainActor
final class LineApi: @preconcurrency LineHostApi {
  private let line: Line

  init(_ line: Line) {
    self.line = line
  }

  func events() -> AsyncThrowingStream<any LineEvent, any Error> { line.events.stream() }

  func start(isCall: Bool) async throws { try await line.start(isCall: isCall) }

  func play(pcm: FlutterStandardTypedData) { line.play(pcm.data) }

  func hush() { line.hush() }

  func setMuted(isMuted: Bool) { line.setMuted(isMuted) }

  func stop() { line.stop() }
}
