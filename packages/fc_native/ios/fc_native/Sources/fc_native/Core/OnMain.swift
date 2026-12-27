import Foundation

/// Runs `work` on the main thread: at once if this is it, because the system may go on as soon as
/// the caller returns.
func onMain(_ work: @escaping @MainActor @Sendable () -> Void) {
  if Thread.isMainThread {
    MainActor.assumeIsolated(work)
  } else {
    DispatchQueue.main.async(execute: work)
  }
}
