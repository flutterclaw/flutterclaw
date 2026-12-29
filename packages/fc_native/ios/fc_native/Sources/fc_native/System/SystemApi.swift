import StoreKit
import UIKit

/// The contract of the process and the phone for one engine. Everything that outlives the engine is
/// in `FcNative`.
@MainActor
final class SystemApi: @preconcurrency SystemHostApi {
  private let native: FcNative

  init(_ native: FcNative) {
    self.native = native
  }

  // MARK: The phone

  func events() -> AsyncThrowingStream<any SystemEvent, any Error> { native.systemEvents.stream() }

  func info() -> NativeInfo { .current(hasSandbox: native.sandbox.isIncluded) }

  /// The country of the account of the App Store, which is what Apple goes by.
  /// Nil until the store knows it, and for a build that did not come from it.
  func storeCountry() async -> String? { await Storefront.current?.countryCode }

  func status() -> NativeStatus { native.status.current() }

  func resources() throws -> NativeResources {
    try NativeError.wrap { try NativeResources.current() }
  }

  func hasUi() -> Bool { !UIApplication.shared.connectedScenes.isEmpty }

  func takeLaunch() -> NativeLaunch? {
    native.launches.take(isVisible: UIApplication.shared.applicationState != .background)
  }

  // MARK: Time in the background

  func acquireLease(lease: NativeLease) async { native.leases.acquire(lease) }

  func reportProgress(leaseId: String, done: Int64, total: Int64, subtitle: String) {
    native.leases.report(leaseId, done: Int(done), total: Int(total), subtitle: subtitle)
  }

  func releaseLease(leaseId: String) { native.leases.release(leaseId) }

  func scheduleWake(atMillis: Int64?) {
    native.wakes.schedule(at: atMillis.map(Date.init(millis:)))
  }

  func setServiceTriggers(triggers: NativeServiceTriggers) {
    native.wakes.wakesWhileCharging = triggers.whileCharging
  }

  func backgroundLimits() -> NativeBackgroundLimits {
    let refresh = UIApplication.shared.backgroundRefreshStatus
    return NativeBackgroundLimits(
      isExemptFromBatteryOptimization: false,
      isBackgroundRestricted: refresh == .restricted,
      standbyBucket: nil,
      isBackgroundRefreshOn: refresh == .available
    )
  }

  // MARK: The service of Android, and what comes closest

  func startService(notice: NativeServiceNotice) throws { try native.service.start(notice) }

  func updateService(notice: NativeServiceNotice) { native.service.update(notice) }

  func stopService() { native.service.stop() }

  func isServiceRunning() -> Bool { native.service.startedAt != nil }

  func wasServiceStoppedByUser() -> Bool { native.service.wasStoppedByUser }

  func setServiceUpkeep(upkeep: NativeServiceUpkeep) {}

  func setSoundUse(use: NativeSoundUse) { native.service.hold.setUse(use) }

  func serviceRun() -> NativeServiceRun? {
    native.service.startedAt.map {
      NativeServiceRun(startedAtMillis: $0.millis, reason: .app, goneSinceMillis: nil)
    }
  }

  func askForBatteryExemption() throws {
    throw NativeError(
      code: "unsupported", message: "iOS optimizes the battery for every app", details: nil)
  }

  /// iOS does not tell an app why it was ended.
  func lastExit() -> NativeExit? { nil }

  // MARK: The screen

  func openSettings(page: NativeSettingsPage) throws { try SettingsPage.open(page) }

  func hasClipboardFiles() -> Bool { PastedFiles.exist() }

  func clipboardFiles(directory: String) async throws -> [NativeFile] {
    try await NativeError.wrap {
      try await PastedFiles.copy(into: URL(fileURLWithPath: directory, isDirectory: true))
    }
  }

  func copyText(text: String, isSecret: Bool) { CopiedText.put(text, isSecret: isSecret) }

  func setKeepAwake(on: Bool) { UIApplication.shared.isIdleTimerDisabled = on }

  func setScreenDimmed(on: Bool) { native.screenDimmer.set(on) }

  func setPrivateScreen(on: Bool) { native.privacyCover.set(on) }

  // MARK: Outside of the app

  func setShortcuts(shortcuts: [NativeShortcut]) { Shortcuts.set(shortcuts) }

  func updateWidget(state: NativeWidgetState) throws {
    try NativeError.wrap { try Extensions.update(state) }
  }

  func setDirectory(agents: [NativeAgentEntry], routines: [NativeRoutineEntry]) throws {
    try NativeError.wrap { try Extensions.update(agents: agents, routines: routines) }
  }

  func answerRequest(id: String, outcome: NativeRequestOutcome, text: String) {
    native.requests.answer(id, outcome, text)
  }

  // MARK: The network

  func startDiscovery(type: String) { native.discovery.start(type) }

  func stopDiscovery(type: String) { native.discovery.stop(type) }

  func announce(type: String, name: String, port: Int64, txt: [String: String]) throws {
    try native.announcer.announce(type: type, name: name, port: Int(port), txt: txt)
  }

  func stopAnnouncing() { native.announcer.stop() }
}
