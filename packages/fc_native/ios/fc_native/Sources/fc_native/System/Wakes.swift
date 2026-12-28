import BackgroundTasks

/// The moments at which iOS wakes the app by itself.
///
/// The system decides when, and whether at all. A refresh lasts half a minute; processing happens
/// while the phone charges and may take minutes. Both stay open for as long as Dart holds leases.
@MainActor
final class Wakes {
  enum Kind: String, CaseIterable {
    case refresh, processing

    /// Listed in Info.plist, relative to the bundle id.
    var identifier: String { "\(Bundle.main.bundleIdentifier ?? "").\(rawValue)" }

    var reason: NativeWakeReason { self == .refresh ? .refresh : .processing }
  }

  /// How long Dart has to start and to take a lease.
  private static var patience: UInt64 { 10 }

  /// While the phone charges, work is offered once in this time.
  private static var chargingInterval: TimeInterval { 12 * 3600 }

  private static var chargingKey: String { "fc_native.wakesWhileCharging" }

  /// The scheduler asks another process, which takes too long for the main thread. One after the
  /// other, so that the latest request is the one that counts.
  private static let scheduler = DispatchQueue(label: "ai.flutterclaw.wakes", qos: .utility)

  var onWoken: ((NativeWakeReason) -> Void)?

  private let leases: Leases
  private let defaults: UserDefaults
  private var open: [Kind: BGTask] = [:]
  private var closing: Task<Void, Never>?

  init(leases: Leases, defaults: UserDefaults = .standard) {
    self.leases = leases
    self.defaults = defaults
  }

  /// Must run before the app finished launching; the system does not accept it later.
  func register() {
    for kind in Kind.allCases {
      let isRegistered = BGTaskScheduler.shared.register(
        forTaskWithIdentifier: kind.identifier, using: .main
      ) { [weak self] task in
        nonisolated(unsafe) let task = task
        MainActor.assumeIsolated { self?.began(task, kind) }
      }
      if !isRegistered {
        Log.system.error("Info.plist does not list \(kind.identifier, privacy: .public)")
      }
    }
  }

  // MARK: Requests

  /// Asks to be woken at `date` or later. Nil takes the request back.
  func schedule(at date: Date?) {
    guard let date else {
      cancel(.refresh)
      return
    }
    submit(.refresh, notBefore: date)
  }

  var wakesWhileCharging: Bool {
    get { defaults.bool(forKey: Self.chargingKey) }
    set {
      let isNew = newValue != wakesWhileCharging
      defaults.set(newValue, forKey: Self.chargingKey)
      if !newValue {
        if isNew { cancel(.processing) }
      } else if isNew {
        submit(.processing, notBefore: nil)
      } else {
        renew()
      }
    }
  }

  /// The system forgets a request, such as after a refusal or on a new phone that got the settings
  /// from a backup.
  private func renew() {
    let submit: @MainActor @Sendable () -> Void = { [weak self] in
      guard let self, self.wakesWhileCharging, self.open[.processing] == nil else { return }
      self.submit(.processing, notBefore: nil)
    }
    // Behind a request that is on its way.
    Self.scheduler.async {
      BGTaskScheduler.shared.getPendingTaskRequests { requests in
        guard !requests.contains(where: { $0.identifier == Kind.processing.identifier }) else {
          return
        }
        DispatchQueue.main.async(execute: submit)
      }
    }
  }

  private func cancel(_ kind: Kind) {
    let identifier = kind.identifier
    Self.scheduler.async {
      BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
    }
  }

  private func submit(_ kind: Kind, notBefore date: Date?) {
    let identifier = kind.identifier
    Self.scheduler.async {
      let request: BGTaskRequest
      switch kind {
      case .refresh:
        request = BGAppRefreshTaskRequest(identifier: identifier)
      case .processing:
        let processing = BGProcessingTaskRequest(identifier: identifier)
        processing.requiresExternalPower = true
        processing.requiresNetworkConnectivity = true
        request = processing
      }
      request.earliestBeginDate = date
      do {
        try BGTaskScheduler.shared.submit(request)
      } catch {
        // The simulator has no scheduler, and the user may have turned Background App Refresh off.
        Log.system.info("iOS will not wake the app: \(error)")
      }
    }
  }

  // MARK: Being awake

  private func began(_ task: BGTask, _ kind: Kind) {
    open[kind] = task
    leases.gain(.wake)
    task.expirationHandler = { [weak self] in
      DispatchQueue.main.async { self?.ranOut(kind) }
    }
    if kind == .processing, wakesWhileCharging {
      submit(.processing, notBefore: Date(timeIntervalSinceNow: Self.chargingInterval))
    }
    onWoken?(kind.reason)
    closeIfIdle(after: Self.patience)
  }

  /// The last lease is over, or a first one was taken.
  func leasesChanged(isEmpty: Bool) {
    guard !open.isEmpty else { return }
    closing?.cancel()
    if isEmpty { closeIfIdle(after: 1) }
  }

  private func closeIfIdle(after seconds: UInt64) {
    closing?.cancel()
    closing = Task { [weak self] in
      do {
        try await Task.sleep(nanoseconds: seconds * 1_000_000_000)
      } catch {
        return
      }
      guard let self, self.leases.isEmpty else { return }
      self.close(success: true)
    }
  }

  private func ranOut(_ kind: Kind) {
    guard let task = open[kind] else { return }
    guard open.count == 1 else {
      // The other one goes on, and with it everything that holds a lease.
      open[kind] = nil
      task.setTaskCompleted(success: false)
      return
    }
    leases.lose(.wake)
    // Dart gets a moment to write down where it was.
    closing?.cancel()
    closing = Task { [weak self] in
      try? await Task.sleep(nanoseconds: 1_000_000_000)
      self?.close(success: false)
    }
  }

  private func close(success: Bool) {
    closing?.cancel()
    closing = nil
    leases.lose(.wake)
    for task in open.values { task.setTaskCompleted(success: success) }
    open = [:]
  }
}
