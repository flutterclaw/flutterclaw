import ActivityKit
import Foundation

/// Shows runs outside of the app. On iOS before 17 there is nothing to show them with.
@MainActor
protocol RunDisplay: AnyObject {
  func show(_ run: RunSpec) async -> Bool
  func end(_ run: RunSpec, linger: TimeInterval) async
  func clear() async
}

/// Runs as Live Activities.
///
/// iOS starts one only while the app is on the screen; an update is possible at any time.
@available(iOS 17.0, *)
@MainActor
final class Runs: RunDisplay {
  private struct Shown {
    let activity: Activity<RunAttributes>
    var state: RunState
    let watch: Task<Void, Never>

    /// Tells the system that a long step still goes on. Stands still with the app when iOS suspends
    /// it, and then the view says that it does not know.
    var renewal: Task<Void, Never>?

    func stop() {
      watch.cancel()
      renewal?.cancel()
    }
  }

  /// The user removed a run from the lock screen.
  private let onHidden: (String) -> Void
  private var shown: [String: Shown] = [:]

  /// Runs the user removed. They do not come back while they last.
  private var hidden: Set<String> = []

  init(onHidden: @escaping (String) -> Void) {
    self.onHidden = onHidden
  }

  func show(_ run: RunSpec) async -> Bool {
    guard !hidden.contains(run.id) else { return false }
    let state = RunState(run)
    if var current = shown[run.id] {
      guard current.state != state else { return true }
      current.state = state
      current.renewal?.cancel()
      current.renewal = renewal(of: current.activity, state)
      shown[run.id] = current
      await current.activity.update(content(state))
      return true
    }
    guard ActivityAuthorizationInfo().areActivitiesEnabled else { return false }
    let attributes = RunAttributes(
      runId: run.id,
      agentId: run.agent.id,
      agentName: run.agent.name,
      orb: run.orbColors.map(UInt32.init(argb:)),
      linkKey: LinkKey.current
    )
    do {
      let activity = try Activity.request(
        attributes: attributes, content: content(state), pushType: nil)
      shown[run.id] = Shown(
        activity: activity, state: state, watch: watch(activity, run.id),
        renewal: renewal(of: activity, state))
      return true
    } catch {
      // The app is in the background, there are too many already, or the texts are too long.
      Log.notices.info("A run is not shown outside of the app: \(error)")
      return false
    }
  }

  func end(_ run: RunSpec, linger: TimeInterval) async {
    hidden.remove(run.id)
    guard let current = shown.removeValue(forKey: run.id) else { return }
    current.stop()
    let policy: ActivityUIDismissalPolicy =
      linger > 0 ? .after(Date(timeIntervalSinceNow: linger)) : .immediate
    await current.activity.end(content(RunState(run)), dismissalPolicy: policy)
  }

  func clear() async {
    for current in shown.values { current.stop() }
    shown = [:]
    for activity in Activity<RunAttributes>.activities {
      await activity.end(nil, dismissalPolicy: .immediate)
    }
  }

  private func content(_ state: RunState) -> ActivityContent<RunState> {
    ActivityContent(state: state, staleDate: state.staleDate, relevanceScore: state.relevance)
  }

  /// Nil for a state that does not grow old.
  private func renewal(
    of activity: Activity<RunAttributes>, _ state: RunState
  ) -> Task<Void, Never>? {
    guard state.staleDate != nil else { return nil }
    return Task { [weak self] in
      while true {
        do {
          try await Task.sleep(nanoseconds: UInt64(RunState.freshness * 0.8) * 1_000_000_000)
        } catch {
          return
        }
        guard let content = self?.content(state) else { return }
        await activity.update(content)
      }
    }
  }

  private func watch(_ activity: Activity<RunAttributes>, _ id: String) -> Task<Void, Never> {
    Task { [weak self] in
      for await state in activity.activityStateUpdates {
        guard !Task.isCancelled else { return }
        if state == .dismissed {
          self?.wasDismissed(id)
          return
        }
      }
    }
  }

  private func wasDismissed(_ id: String) {
    guard let gone = shown.removeValue(forKey: id) else { return }
    gone.stop()
    hidden.insert(id)
    onHidden(id)
  }
}
