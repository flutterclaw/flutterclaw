import ActivityKit
import Foundation

/// Shows runs outside of the app. On iOS before 17 there is nothing to show them with.
@MainActor
protocol RunDisplay: AnyObject {
  func show(_ run: RunSpec) async -> Bool
  func end(_ run: RunSpec, linger: TimeInterval) async
  func clear() async

  /// That the agents answer although the app is not on the screen. See `BackgroundHold`.
  func showService(_ notice: NativeServiceNotice, since: Date) async

  /// The system has ended it, so nobody knows whether they still do.
  func doubtService() async
  func endService() async

  /// The process ends in this moment, and nothing that is shown may outlive it.
  func endAtOnce()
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

    /// Shown as if it was old, although nothing has changed.
    var isDoubted = false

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
    await show(run.id, RunState(run)) {
      RunAttributes(
        runId: run.id,
        agentId: run.agent.id,
        agentName: run.agent.name,
        orb: run.orbColors.map(UInt32.init(argb:)),
        linkKey: LinkKey.current
      )
    }
  }

  private func show(
    _ id: String, _ state: RunState, _ attributes: () -> RunAttributes
  ) async -> Bool {
    guard !hidden.contains(id) else { return false }
    if var current = shown[id] {
      guard current.state != state || current.isDoubted else { return true }
      current.state = state
      current.isDoubted = false
      current.renewal?.cancel()
      current.renewal = renewal(of: current.activity, state)
      shown[id] = current
      await current.activity.update(content(state))
      return true
    }
    guard ActivityAuthorizationInfo().areActivitiesEnabled else { return false }
    do {
      let activity = try Activity.request(
        attributes: attributes(), content: content(state), pushType: nil)
      shown[id] = Shown(
        activity: activity, state: state, watch: watch(activity, id),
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

  func showService(_ notice: NativeServiceNotice, since: Date) async {
    // The colors that the app gave the widgets last.
    let look = WidgetSnapshot.file.read()
    let state = RunState(notice, since: since, look: look)
    _ = await show(RunState.serviceId, state) {
      RunAttributes(
        runId: RunState.serviceId, agentId: "", agentName: notice.title, orb: state.orb ?? [],
        linkKey: LinkKey.current)
    }
  }

  func doubtService() async {
    guard var current = shown[RunState.serviceId] else { return }
    current.isDoubted = true
    current.renewal?.cancel()
    current.renewal = nil
    shown[RunState.serviceId] = current
    await current.activity.update(
      ActivityContent(state: current.state, staleDate: Date(), relevanceScore: 0))
  }

  func endService() async {
    hidden.remove(RunState.serviceId)
    guard let current = shown.removeValue(forKey: RunState.serviceId) else { return }
    current.stop()
    await current.activity.end(nil, dismissalPolicy: .immediate)
  }

  func endAtOnce() {
    let done = DispatchSemaphore(value: 0)
    Task.detached {
      for activity in Activity<RunAttributes>.activities {
        await activity.end(nil, dismissalPolicy: .immediate)
      }
      done.signal()
    }
    // iOS gives an app that ends about five seconds.
    _ = done.wait(timeout: .now() + 2)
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
          try await Task.sleep(nanoseconds: UInt64(state.freshness * 0.8) * 1_000_000_000)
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
        switch state {
        case .dismissed:
          self?.wasDismissed(id)
          return
        case .ended:
          self?.wasEnded(id)
          return
        default: break
        }
      }
    }
  }

  /// iOS takes an activity away after eight hours. It may be shown anew when the app is open.
  private func wasEnded(_ id: String) {
    shown.removeValue(forKey: id)?.stop()
  }

  private func wasDismissed(_ id: String) {
    guard let gone = shown.removeValue(forKey: id) else { return }
    gone.stop()
    hidden.insert(id)
    onHidden(id)
  }
}
