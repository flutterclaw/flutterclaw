import BackgroundTasks

/// Work the user started with a tap, which iOS 26 lets us finish after the app left the screen.
///
/// The system shows it with its progress and a button that cancels it. It is asked for while the
/// app is on the screen and may be refused, which only means that the work has the usual seconds.
@available(iOS 26.0, *)
@MainActor
final class ContinuedWork: WorkExtender {
  private struct Job {
    let requestId: String
    let title: String
    var subtitle: String
    var progress = WorkProgress()
    var task: BGContinuedProcessingTask?
  }

  /// Info.plist allows every identifier that begins with this.
  static var prefix: String { "\(Bundle.main.bundleIdentifier ?? "").turn." }

  var onEnded: ((String) -> Void)?

  private var jobs: [String: Job] = [:]

  func covers(_ leaseId: String) -> Bool { jobs[leaseId]?.task != nil }

  func start(_ lease: NativeLease) async {
    guard jobs[lease.id] == nil else { return }
    // One identifier per request: registering one a second time ends the process.
    let requestId = Self.prefix + UUID().uuidString
    let leaseId = lease.id
    let isRegistered = BGTaskScheduler.shared.register(
      forTaskWithIdentifier: requestId, using: .main
    ) { [weak self] task in
      nonisolated(unsafe) let task = task
      MainActor.assumeIsolated { self?.didStart(task, for: leaseId) }
    }
    guard isRegistered else {
      Log.system.error("iOS did not accept a task that continues in the background")
      return
    }
    jobs[leaseId] = Job(requestId: requestId, title: lease.title, subtitle: lease.subtitle)
    let title = lease.title
    let subtitle = lease.subtitle
    do {
      // The scheduler asks another process, which takes too long for the main thread.
      try await Task.detached(priority: .userInitiated) {
        let request = BGContinuedProcessingTaskRequest(
          identifier: requestId, title: title, subtitle: subtitle)
        request.strategy = .fail
        try BGTaskScheduler.shared.submit(request)
      }.value
    } catch {
      jobs[leaseId] = nil
      Log.system.info("The work will not continue in the background: \(error)")
    }
  }

  func report(_ leaseId: String, done: Int, total: Int, subtitle: String) {
    guard var job = jobs[leaseId] else { return }
    job.progress.report(done: done, total: total)
    if !subtitle.isEmpty, subtitle != job.subtitle {
      job.subtitle = subtitle
      job.task?.updateTitle(job.title, subtitle: subtitle)
    }
    if let task = job.task { show(job.progress, on: task) }
    jobs[leaseId] = job
  }

  func finish(_ leaseId: String) {
    guard let job = jobs.removeValue(forKey: leaseId) else { return }
    if let task = job.task {
      task.progress.completedUnitCount = task.progress.totalUnitCount
      task.setTaskCompleted(success: true)
    } else {
      BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: job.requestId)
    }
  }

  private func didStart(_ task: BGTask, for leaseId: String) {
    guard let task = task as? BGContinuedProcessingTask, var job = jobs[leaseId],
      job.requestId == task.identifier
    else {
      // The work was done before the system came to it.
      task.setTaskCompleted(success: true)
      return
    }
    task.expirationHandler = { [weak self] in
      Task { @MainActor in self?.didEnd(leaseId) }
    }
    job.task = task
    jobs[leaseId] = job
    task.updateTitle(job.title, subtitle: job.subtitle)
    show(job.progress, on: task)
  }

  /// The user pressed the button that cancels, or the system needs its resources back.
  private func didEnd(_ leaseId: String) {
    guard let job = jobs.removeValue(forKey: leaseId) else { return }
    job.task?.setTaskCompleted(success: false)
    onEnded?(leaseId)
  }

  private func show(_ progress: WorkProgress, on task: BGContinuedProcessingTask) {
    task.progress.totalUnitCount = Int64(WorkProgress.total)
    task.progress.completedUnitCount = Int64(progress.completed)
  }
}
