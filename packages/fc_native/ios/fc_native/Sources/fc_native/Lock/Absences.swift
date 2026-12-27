import Foundation

/// Remembers when the app left the screen. The clock runs from the start of the phone, also while
/// it sleeps, and nobody can set it.
@MainActor
final class Absences {
  /// In milliseconds.
  private let now: () -> Int64
  private var leftAt: Int64?
  private var isErrand = false

  init(now: @escaping () -> Int64 = Absences.sinceStart) {
    self.now = now
  }

  var last: NativeAbsence? {
    guard let leftAt else { return nil }
    return NativeAbsence(millis: now() - leftAt, isErrand: isErrand)
  }

  /// - Parameter isErrand: a page of the system that the app opened was on the screen.
  func didEnterBackground(isErrand: Bool) {
    leftAt = now()
    self.isErrand = isErrand
  }

  /// Unlike `ProcessInfo.systemUptime` this one counts sleep.
  nonisolated private static func sinceStart() -> Int64 {
    var time = timespec()
    clock_gettime(CLOCK_MONOTONIC_RAW, &time)
    return Int64(time.tv_sec) * 1000 + Int64(time.tv_nsec) / 1_000_000
  }
}
