import UIKit
import os

extension NativeInfo {
  /// The phone and this build.
  @MainActor
  static func current(hasSandbox: Bool, bundle: Bundle = .main) -> NativeInfo {
    let device = UIDevice.current
    func text(_ key: String) -> String { bundle.object(forInfoDictionaryKey: key) as? String ?? "" }
    var hasLiveRuns = false
    if #available(iOS 17.0, *) { hasLiveRuns = true }
    return NativeInfo(
      osVersion: device.systemVersion,
      apiLevel: Int64(ProcessInfo.processInfo.operatingSystemVersion.majorVersion),
      manufacturer: "Apple",
      model: modelIdentifier(),
      // Apps without a special entitlement get "iPhone" here, which is still readable.
      deviceName: device.name,
      isTablet: device.userInterfaceIdiom == .pad,
      appVersion: text("CFBundleShortVersionString"),
      buildNumber: text("CFBundleVersion"),
      packageName: bundle.bundleIdentifier ?? "",
      flavor: "ios",
      hasSandbox: hasSandbox,
      hasScreenControl: false,
      hasLiveRuns: hasLiveRuns
    )
  }

  /// `iPhone17,1`, also in the simulator, where the kernel only knows the Mac.
  private static func modelIdentifier() -> String {
    if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
      return simulated
    }
    var info = utsname()
    guard uname(&info) == 0 else { return "unknown" }
    return withUnsafeBytes(of: &info.machine) { bytes in
      String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }
  }
}

extension NativeResources {
  private static let startedAt = Date()

  /// Call once early, so that the uptime counts from the start of the process.
  static func startClock() { _ = startedAt }

  /// The storage may be shown to the user and used to decide what fits. Apple does not allow it to
  /// leave the phone, so it must not reach a model that runs elsewhere.
  static func current() throws -> NativeResources {
    let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    let values = try home.resourceValues(forKeys: [
      .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
    ])
    return NativeResources(
      totalMemory: Int64(clamping: ProcessInfo.processInfo.physicalMemory),
      // What this process may still use before the system ends it.
      availableMemory: Int64(clamping: os_proc_available_memory()),
      totalStorage: Int64(values.volumeTotalCapacity ?? 0),
      freeStorage: values.volumeAvailableCapacityForImportantUsage ?? 0,
      // Of the process: reading that of the phone counts as fingerprinting.
      uptimeSeconds: Int64(Date().timeIntervalSince(startedAt)),
      isMemoryLow: false,
      lowMemoryLimit: nil,
      isDozing: false
    )
  }
}
