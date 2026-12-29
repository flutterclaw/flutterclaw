import Foundation

/// The time for `Sandbox` and what belongs to it, so that a test does not have to wait for it.
protocol SandboxTime: Sendable {
  /// Throws when the task is cancelled before.
  func sleep(seconds: Double) async throws
}

struct RealTime: SandboxTime {
  func sleep(seconds: Double) async throws {
    try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
  }
}
