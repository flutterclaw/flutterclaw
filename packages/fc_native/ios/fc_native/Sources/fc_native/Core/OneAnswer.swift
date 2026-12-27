import Foundation

/// A continuation that more than one side may answer, such as a system that calls back late or not
/// at all and a time limit. The first answer wins.
final class OneAnswer<Value: Sendable>: @unchecked Sendable {
  private let lock = NSLock()
  private var continuation: CheckedContinuation<Value, any Error>?

  init(_ continuation: CheckedContinuation<Value, any Error>) {
    self.continuation = continuation
  }

  func succeed(_ value: Value) { take()?.resume(returning: value) }

  func fail(_ error: any Error) { take()?.resume(throwing: error) }

  private func take() -> CheckedContinuation<Value, any Error>? {
    lock.lock()
    defer { lock.unlock() }
    defer { continuation = nil }
    return continuation
  }
}
