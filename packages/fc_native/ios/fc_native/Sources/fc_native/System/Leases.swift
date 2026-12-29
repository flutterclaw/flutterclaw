import Foundation

/// Extends one lease beyond the common time in the background. See `ContinuedWork`.
@MainActor
protocol WorkExtender: AnyObject {
  /// Called when the user or the system ended the work of a lease.
  var onEnded: ((String) -> Void)? { get set }

  func start(_ lease: NativeLease) async
  func covers(_ leaseId: String) -> Bool
  func report(_ leaseId: String, done: Int, total: Int, subtitle: String)
  func finish(_ leaseId: String)
}

/// The work that must go on while the app is not on the screen.
///
/// Leases cost nothing while the app is on the screen. In the background they all share the time
/// that iOS gives, or that of a background task that is running, and end together with it. Work the
/// user started can have time of its own. As long as it goes on the process is awake, so the others
/// go on as well: an agent that handed out a part of its work waits for those who do it.
@MainActor
final class Leases {
  /// What keeps the process awake for all leases together.
  struct Cover: OptionSet {
    let rawValue: Int
    static let time = Cover(rawValue: 1)
    static let wake = Cover(rawValue: 2)

    /// The whole app goes on, see `BackgroundHold`.
    static let hold = Cover(rawValue: 4)
  }

  /// A lease is over although Dart did not release it.
  var onExpired: ((String) -> Void)?

  /// The first lease was taken (false) or the last one is over (true).
  var onEmptyChanged: ((Bool) -> Void)?

  /// The app is not on the screen and nothing holds it any more, so the system may suspend it soon.
  var onFree: (() -> Void)?

  /// Not a lease of Dart: see `holdBriefly`.
  private static var wakeId: String { "native.wake" }

  private let time: any BackgroundTimeSource
  private let extender: (any WorkExtender)?
  private var limits: [String: Task<Void, Never>] = [:]
  private var cover: Cover = []
  private var isInBackground: Bool
  private var isEndingAll = false

  var isEmpty: Bool { limits.isEmpty }

  init(time: any BackgroundTimeSource, extender: (any WorkExtender)?, isInBackground: Bool) {
    self.time = time
    self.extender = extender
    self.isInBackground = isInBackground
    time.onRunningOut = { [weak self] in self?.lose(.time) }
    extender?.onEnded = { [weak self] id in self?.expire(id) }
  }

  // MARK: What Dart asks for

  func acquire(_ lease: NativeLease) {
    hold(lease.id, seconds: lease.limitSeconds)
    guard lease.isUserStarted, !isInBackground, let extender else { return }
    // The work begins at once. The system asks another process whether it may have time of its
    // own, and nobody should wait longer for an answer because of that.
    Task {
      await extender.start(lease)
      // The lease may be over by now, while the system was still thinking about it.
      if limits[lease.id] == nil { extender.finish(lease.id) }
    }
  }

  /// Keeps the process awake until Dart had the time to start and to take a lease of its own,
  /// after something woke the app in the background.
  func holdBriefly() { holdBriefly(seconds: 10) }

  /// The same for as long as iOS allows: Dart says goodbye to everybody it is connected with, or
  /// `BackgroundHold` tries whether it may go on.
  func holdForGoodbye() { holdBriefly(seconds: 25) }

  private func holdBriefly(seconds: Int64) {
    guard isInBackground else { return }
    hold(Self.wakeId, seconds: seconds)
  }

  func report(_ id: String, done: Int, total: Int, subtitle: String) {
    guard limits[id] != nil else { return }
    extender?.report(id, done: done, total: total, subtitle: subtitle)
  }

  func release(_ id: String) {
    guard let limit = limits.removeValue(forKey: id) else { return }
    limit.cancel()
    extender?.finish(id)
    if isEmpty {
      becameEmpty()
    } else if cover.isEmpty, !isEndingAll, !isExtended {
      // The work that kept the process awake is over. For the others there is what is left.
      holdTimeIfNeeded()
    }
  }

  // MARK: What the system does

  func didEnterBackground() {
    isInBackground = true
    holdTimeIfNeeded()
    tellIfFree()
  }

  func willEnterForeground() {
    isInBackground = false
    cover.remove(.time)
    time.end()
  }

  func gain(_ gained: Cover) {
    cover.insert(gained)
    guard gained == .hold, cover.contains(.time) else { return }
    // Nobody has to count seconds now.
    cover.remove(.time)
    time.end()
  }

  /// The app is not held any more. Unlike after `lose`, what still works gets the time that iOS
  /// gives everybody.
  func loseHold() {
    cover.remove(.hold)
    holdForGoodbye()
    holdTimeIfNeeded()
  }

  func lose(_ lost: Cover) {
    cover.remove(lost)
    guard !isEmpty else { return tellIfFree() }
    guard isInBackground, cover.isEmpty, !isExtended else { return }
    isEndingAll = true
    defer { isEndingAll = false }
    for id in limits.keys.sorted() { expire(id) }
  }

  // MARK: -

  private var isExtended: Bool {
    guard let extender else { return false }
    return limits.keys.contains(where: extender.covers)
  }

  private func hold(_ id: String, seconds: Int64) {
    let wasEmpty = isEmpty
    let nanoseconds = UInt64(min(max(1, seconds), 86_400)) * 1_000_000_000
    limits.removeValue(forKey: id)?.cancel()
    limits[id] = Task { [weak self] in
      do {
        try await Task.sleep(nanoseconds: nanoseconds)
      } catch {
        return
      }
      self?.expire(id)
    }
    if wasEmpty { onEmptyChanged?(false) }
    holdTimeIfNeeded()
  }

  private func holdTimeIfNeeded() {
    guard isInBackground, !isEmpty, cover.isDisjoint(with: [.time, .hold]) else { return }
    cover.insert(.time)
    time.begin()
  }

  private func expire(_ id: String) {
    guard limits[id] != nil else { return }
    if id != Self.wakeId { onExpired?(id) }
    release(id)
  }

  /// Whatever covers more than the usual seconds, such as a background task, keeps the app awake also
  /// while no lease is held.
  private func tellIfFree() {
    if isInBackground, isEmpty, cover.subtracting(.time).isEmpty { onFree?() }
  }

  private func becameEmpty() {
    onEmptyChanged?(true)
    tellIfFree()
    // Dart may write down what it did with the last bit of the time. The end of the time itself
    // ends the assertion in any case.
    guard cover.contains(.time) else { return }
    Task { [weak self] in
      try? await Task.sleep(nanoseconds: 1_000_000_000)
      guard let self, self.isEmpty else { return }
      self.cover.remove(.time)
      self.time.end()
    }
  }
}
