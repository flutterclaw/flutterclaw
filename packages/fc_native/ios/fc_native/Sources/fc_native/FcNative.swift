import Intents
import UIKit

/// What this package keeps for as long as the process lives, with or without Dart.
///
/// iOS starts the app for a button of a notification, a background task or Siri, often without
/// a window. This object hears it first, starts Dart when it is needed, and keeps
/// everything until Dart asks.
@MainActor
public final class FcNative {
  public static let shared = FcNative()

  /// Posted when Siri and Shortcuts must offer other agents or routines.
  public static let directoryDidChange = Notification.Name("ai.flutterclaw.directoryDidChange")

  /// For what must survive the process and is of no use to the extensions. Not in the backup: buttons
  /// that were pressed and alarms that were set mean nothing to another phone.
  static let folder: URL = {
    var folder = FileManager.default
      .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("fc_native", isDirectory: true)
    do {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try folder.setResourceValues(values)
    } catch {
      Log.system.error("Cannot prepare the folder: \(error)")
    }
    return folder
  }()

  let systemEvents = EventHub<any SystemEvent>()
  let noticeEvents = NoticeEvents(
    journal: EventJournal(folder: FcNative.folder.appendingPathComponent("notices")))

  private let dart = DartStarter()
  let status = StatusMonitor()
  let leases: Leases
  let wakes: Wakes
  let launches: Launches
  let requests: Requests
  let discovery = Discovery()
  let announcer = Announcer()
  let privacyCover = PrivacyCover()
  let screenDimmer = ScreenDimmer()
  let windowCover = WindowCover()
  let absences = Absences()
  let papers = PaperShelf()
  let hearing = Hearing()
  let speaker = Speaker()
  let line = Line()
  let builtIn = BuiltIn(
    openModels: OpenModels(isInBackground: UIApplication.shared.applicationState == .background))
  let playing = Playing()
  let places = Places(
    journal: EventJournal(folder: FcNative.folder.appendingPathComponent("places")))
  let sandbox = Sandbox.ofThisPhone()
  let noticeCenter: NoticeCenter
  let timedNotices: TimedNotices
  let runs: (any RunDisplay)?
  let service: AwakeService

  private let sandboxTime = BackgroundTime()
  private var observers: [any NSObjectProtocol] = []
  private var memoryPressure: (any DispatchSourceMemoryPressure)?

  private init() {
    NativeResources.startClock()
    var extender: (any WorkExtender)?
    if #available(iOS 26.0, *) { extender = ContinuedWork() }
    leases = Leases(
      time: BackgroundTime(), extender: extender,
      isInBackground: UIApplication.shared.applicationState == .background)
    wakes = Wakes(leases: leases)
    let events = systemEvents
    launches = Launches(events: events)
    requests = Requests { events.send(Requested(request: $0)) }
    let notices = noticeEvents
    let center = NoticeCenter(events: notices)
    noticeCenter = center
    timedNotices = TimedNotices(permission: { await center.permission() })
    if #available(iOS 17.0, *) {
      runs = Runs { id in notices.send(NoticeRecord(kind: .hidden, id: id)) }
    } else {
      runs = nil
    }
    service = AwakeService(
      hold: BackgroundHold(isInBackground: UIApplication.shared.applicationState == .background),
      display: runs)
    connect()
  }

  // MARK: From the app

  /// Call this before `application(_:didFinishLaunchingWithOptions:)` returns. iOS accepts the
  /// owner of notifications and of background tasks only until then.
  ///
  /// - Parameter startDart: starts an engine without a window and registers the plugins with it. Until
  ///   Dart runs, everything waits.
  public func didFinishLaunching(startDart: @escaping () -> Void) {
    dart.start = startDart
    noticeCenter.install()
    wakes.register()
    sandbox.tidyUp()
    do {
      try LinkKey.create()
    } catch {
      Log.system.error("Widgets can only open the app: \(error)")
    }
  }

  /// A window opened, or came back, with a reason.
  public func open(_ url: URL) {
    launches.open(url)
  }

  /// False when the entry comes from an older version of the app.
  public func open(_ shortcut: UIApplicationShortcutItem) -> Bool {
    launches.open(shortcut)
  }

  /// False for an activity that is not ours. Siri and the share sheet suggest a chat with an agent
  /// they learned about; see `AgentMessage`.
  public func open(_ activity: NSUserActivity) -> Bool {
    guard let intent = activity.interaction?.intent as? INSendMessageIntent,
      let agentId = AgentMessage.agentId(in: intent)
    else { return false }
    launches.open(OpenLink(.chat(nil), agentId: agentId))
    return true
  }

  // MARK: From the plugin

  func didStartDart(_ plugin: FcNativePlugin) {
    dart.didStart(plugin)
  }

  func didStopDart(_ plugin: FcNativePlugin) {
    guard dart.didStop(plugin) else { return }
    systemEvents.disconnect()
    noticeEvents.hub.disconnect()
    places.crossings.hub.disconnect()
    hearing.stop()
    speaker.stop()
    speaker.events.disconnect()
    line.stop()
    line.events.disconnect()
    builtIn.stop()
    builtIn.events.disconnect()
    sandbox.events.disconnect()
    playing.hide()
    playing.events.disconnect()
    // Nobody is left who could answer.
    service.stop()
    Task { await papers.closeAll() }
  }

  // MARK: From App Intents

  /// Opens a place in the app. The caller brings the app to the screen.
  public func open(_ link: OpenLink) {
    launches.open(link)
  }

  /// Asks an agent and waits for the answer, for `seconds` at most.
  public func ask(_ text: String, agentId: String?, seconds: Int) async -> NativeAnswer {
    wake()
    return await requests.ask(
      .ask, agentId: agentId, routineId: nil, text: text, seconds: seconds)
  }

  public func runRoutine(_ id: String, seconds: Int) async -> NativeAnswer {
    wake()
    return await requests.ask(
      .runRoutine, agentId: nil, routineId: id, text: "", seconds: seconds)
  }

  /// The user pressed a button of a run on the lock screen.
  public func pressed(runId: String, buttonId: String, payload: String) {
    wake()
    guard runId != RunState.serviceId else {
      service.stopForUser()
      return
    }
    noticeEvents.send(
      NoticeRecord(kind: .pressed, id: runId, buttonId: buttonId, payload: payload))
  }

  // MARK: -

  /// Makes sure that Dart runs and has the time to look at what happened.
  private func wake() {
    leases.holdBriefly()
    dart.ensure()
  }

  private func connect() {
    let events = systemEvents
    status.onChange = { events.send(StatusChanged(status: $0)) }
    leases.onExpired = { events.send(LeaseExpired(leaseId: $0)) }
    leases.onFree = { [weak self] in self?.putSandboxToSleep() }
    leases.onEmptyChanged = { [weak self] in self?.wakes.leasesChanged(isEmpty: $0) }
    wakes.onWoken = { [weak self] reason in
      events.send(Woken(reason: reason))
      self?.dart.ensure()
    }
    launches.onRunOpened = { [weak self] id, payload in
      self?.noticeEvents.send(NoticeRecord(kind: .opened, id: id, payload: payload))
    }
    noticeCenter.onWoken = { [weak self] in self?.wake() }
    places.onCrossed = { [weak self] in self?.wake() }
    service.hold.onHolding = { [weak self] isHolding in
      if isHolding { self?.leases.gain(.hold) } else { self?.leases.loseHold() }
    }
    // Also when the system has woken the app only to tell it that a telephone call is over.
    service.hold.onTrying = { [weak self] in self?.leases.holdForGoodbye() }
    service.onStopped = { events.send(ServiceStopped(by: $0)) }
    // What was connected may be gone by now, as after a pulse of the service of Android.
    service.onBack = { events.send(Woken(reason: .pulse)) }
    discovery.onFound = { events.send(PeerFound(peer: $0)) }
    discovery.onLost = { events.send(PeerLost(name: $0, type: $1)) }
    discovery.onDenied = { events.send(DiscoveryDenied(type: $0)) }
    events.onListening = { [weak self] in self?.listening($0) }

    observe(UIApplication.didEnterBackgroundNotification) {
      $0.absences.didEnterBackground()
      // First, because leases need no time of their own if this succeeds.
      $0.service.hold.didEnterBackground()
      $0.leases.didEnterBackground()
      $0.builtIn.openModels.didEnterBackground()
    }
    observe(UIApplication.willEnterForegroundNotification) {
      $0.leases.willEnterForeground()
      $0.service.willEnterForeground()
      $0.builtIn.openModels.willEnterForeground()
    }
    observe(UIApplication.didBecomeActiveNotification) {
      // The first window after a start in the background may come without the notification above.
      $0.leases.willEnterForeground()
      $0.service.didBecomeActive()
      $0.builtIn.openModels.willEnterForeground()
      $0.launches.collectShares()
      $0.noticeCenter.removeExpired()
      $0.places.didBecomeActive()
    }
    observe(UIApplication.willTerminateNotification) { $0.service.willTerminate() }
    observe(UIScene.willConnectNotification) { $0.systemEvents.send(UiAttached(isAttached: true)) }
    observe(UIScene.didDisconnectNotification) {
      $0.systemEvents.send(UiAttached(isAttached: false))
    }
    observe(UIApplication.didReceiveMemoryWarningNotification) {
      $0.sandbox.room.memoryIsLow()
      $0.memoryLow(isCritical: true)
    }
  }

  private func observe(
    _ name: Notification.Name, _ action: @escaping @MainActor (FcNative) -> Void
  ) {
    observers.append(
      NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) {
        [weak self] _ in
        MainActor.assumeIsolated { if let self { action(self) } }
      })
  }

  /// A suspended app cannot write what its Linux has not written yet, and iOS ends the largest first.
  private func putSandboxToSleep() {
    guard sandbox.isAwake else { return }
    sandboxTime.begin()
    Task {
      await sandbox.prepareForSuspension()
      sandboxTime.end()
    }
  }

  /// Nothing is watched while nobody listens.
  private func listening(_ isListening: Bool) {
    guard isListening else {
      status.stop()
      memoryPressure?.cancel()
      memoryPressure = nil
      return
    }
    status.start()
    guard memoryPressure == nil else { return }
    let source = DispatchSource.makeMemoryPressureSource(eventMask: .warning, queue: .main)
    source.setEventHandler { [weak self] in
      MainActor.assumeIsolated { self?.memoryLow(isCritical: false) }
    }
    source.activate()
    memoryPressure = source
  }

  private func memoryLow(isCritical: Bool) {
    builtIn.openModels.memoryLow()
    guard systemEvents.isListening else { return }
    systemEvents.send(MemoryLow(isCritical: isCritical))
  }
}
